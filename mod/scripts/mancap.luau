--!strict
-- ManCap: restraint and physical escort prototype for VISE.
-- LT + face button chords control grab, cuffs and throws; d-pad selects car doors.
-- Keyboard controls remain available for fallback and debugging.

local BUILD_ID = "0.5.1"
local status_text = "Hold LT: A grab, X cuffs, Y low throw, B high throw."
local restrained_ped: string? = nil
local grabbed_active = false
local seated_active = false
local cuffed_active = false
local previous_lt_down = false
local pending_action: string? = nil
local ESCORT_OFFSET_X = 0.65
local ESCORT_OFFSET_Y = 0.0
local TARGET_RADIUS = 8.0

local function diagnostic(event: string, detail: string)
    pcall(vise.log, ("ManCap: %s | %s"):format(event, detail))
end

local function toast(message: string)
    status_text = message
    diagnostic("status", message)
    local ok, err = pcall(vise.gameui.notice, "toast", "MANCAP", message, nil, 3)
    if not ok then
        diagnostic("toast_error", tostring(err))
    end
end

local function is_valid_npc(entity: string?): boolean
    if entity == nil or not vise.native.handle_valid(entity) then
        return false
    end
    local exists_ok, exists_or_error = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", entity)
    if not exists_ok then
        diagnostic("entity_check_error", tostring(exists_or_error))
        return false
    end
    if not exists_or_error then
        return false
    end
    local ped_ok, ped_or_error = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", entity)
    if not ped_ok then
        diagnostic("ped_check_error", tostring(ped_or_error))
        return false
    end
    if not ped_or_error then
        return false
    end
    local player_ok, player_or_error = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", entity)
    if not player_ok then
        diagnostic("player_check_error", tostring(player_or_error))
        return false
    end
    return not player_or_error
end

local function handle_from_buffer(out_handle: buffer): string?
    local handle = buffer.readstring(out_handle, 0, 16)
    if type(handle) == "string" and #handle == 16 and vise.native.handle_valid(handle) then
        return handle
    end
    return nil
end

local function player_ped(): string?
    local ok, result = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok then
        diagnostic("player_error", "PLAYER_PED_ID failed: " .. tostring(result))
        return nil
    end
    if not vise.native.handle_valid(result) then
        diagnostic("player_error", "PLAYER_PED_ID returned an invalid handle")
        return nil
    end
    return result
end

local function target_is_near(player: string, target: string, source: string): boolean
    local player_ok, px_or_error, py, pz = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not player_ok then
        diagnostic("target_error", source .. " player position failed: " .. tostring(px_or_error))
        return false
    end
    local target_ok, tx_or_error, ty, tz = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", target, true)
    if not target_ok then
        diagnostic("target_error", source .. " NPC position failed: " .. tostring(tx_or_error))
        return false
    end
    local dx = tx_or_error - px_or_error
    local dy = ty - py
    local dz = tz - pz
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    if distance > TARGET_RADIUS then
        diagnostic("target", source .. " target rejected at " .. string.format("%.1f", distance) .. "m")
        return false
    end
    diagnostic("target", source .. " target accepted at " .. string.format("%.1f", distance) .. "m")
    return true
end

local function target_from_interaction(player: string): string?
    local out_handle = buffer.create(16)
    local ok, found_or_error = pcall(
        vise.native.call,
        "PLAYER::GET_PLAYER_INTERACTION_TARGET_ENTITY",
        "i32,buf,b,b->b",
        0,
        out_handle,
        false,
        false
    )
    if not ok then
        diagnostic("target_error", "interaction-target native failed: " .. tostring(found_or_error))
        return nil
    end
    if not found_or_error then
        diagnostic("target", "interaction target unavailable; trying next method")
        return nil
    end
    local target = handle_from_buffer(out_handle)
    if not is_valid_npc(target) then
        diagnostic("target", "interaction target was not a non-player pedestrian")
        return nil
    end
    if not target_is_near(player, target :: string, "interaction") then
        return nil
    end
    diagnostic("target", "selected facing/interaction NPC")
    return target
end

local function target_from_free_aim(player: string): string?
    local out_handle = buffer.create(16)
    local ok, found_or_error = pcall(
        vise.native.call,
        "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT",
        "i32,buf->b",
        0,
        out_handle
    )
    if not ok then
        diagnostic("target_error", "free-aim native failed: " .. tostring(found_or_error))
        return nil
    end
    if not found_or_error then
        diagnostic("target", "free-aim target unavailable; trying nearby NPCs")
        return nil
    end
    local target = handle_from_buffer(out_handle)
    if not is_valid_npc(target) then
        diagnostic("target", "free-aim target was not a non-player pedestrian")
        return nil
    end
    if not target_is_near(player, target :: string, "free-aim") then
        return nil
    end
    diagnostic("target", "selected free-aim NPC")
    return target
end

local function target_from_vehicle_occupant(player: string): string?
    local pos_ok, x_or_error, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not pos_ok then
        diagnostic("target_error", "vehicle-occupant player position failed: " .. tostring(x_or_error))
        return nil
    end
    local vehicle_ok, vehicle_or_error = pcall(
        vise.native.call,
        "VEHICLE::GET_CLOSEST_VEHICLE",
        "v3,f32,u64,i32->h",
        x_or_error, y, z,
        TARGET_RADIUS,
        0,
        70
    )
    if not vehicle_ok then
        diagnostic("target_error", "vehicle-occupant lookup failed: " .. tostring(vehicle_or_error))
        return nil
    end
    local vehicle = vehicle_or_error
    if not vise.native.handle_valid(vehicle) or not target_is_near(player, vehicle, "occupied-vehicle") then
        return nil
    end
    for _, seat in ipairs({ -1, 0, 1, 2 }) do
        local ped_ok, ped_or_error = pcall(
            vise.native.call,
            "VEHICLE::GET_PED_IN_VEHICLE_SEAT",
            "h,i32->h",
            vehicle,
            seat
        )
        if not ped_ok then
            diagnostic("target_error", "GET_PED_IN_VEHICLE_SEAT failed: " .. tostring(ped_or_error))
            return nil
        end
        local ped = ped_or_error
        if is_valid_npc(ped) then
            diagnostic("target", "selected NPC seated in nearby vehicle at seat " .. tostring(seat))
            return ped
        end
    end
    return nil
end

local function target_from_nearby(player: string): string?
    -- GTA VI nearby-ped array finds peds the old closest-ped query skips.
    local out_array = buffer.create(16)
    local call_ok, call_error = pcall(
        vise.native.call,
        "PED::GET_PED_NEARBY_PEDS",
        "h,buf,i32->",
        player,
        out_array,
        0
    )
    if not call_ok then
        diagnostic("target_error", "GET_PED_NEARBY_PEDS failed: " .. tostring(call_error))
        return nil
    end

    local low = buffer.readu32(out_array, 0)
    local high = buffer.readu32(out_array, 4)
    local array_address = low + high * 4294967296
    if array_address < 65536 then
        diagnostic("target", "nearby-ped array pointer was empty")
        return nil
    end
    local header_ok, header = pcall(function() return vise.memory.read(array_address, 0x28) end)
    if not header_ok or header == nil then
        diagnostic("target_error", "nearby-ped array header was unreadable")
        return nil
    end
    local count = buffer.readu32(header, 0x10)
    if count > 64 then
        diagnostic("target_error", "nearby-ped array count was invalid: " .. tostring(count))
        return nil
    end
    if count == 0 then
        diagnostic("target", "nearby-ped array was empty")
        return nil
    end
    local entries_ok, entries = pcall(function() return vise.memory.read(array_address, 0x28 + count * 16) end)
    if not entries_ok or entries == nil then
        diagnostic("target_error", "nearby-ped entries were unreadable")
        return nil
    end

    local camera_ok, cx, cy, cz = pcall(vise.native.call, "CAM::GET_GAMEPLAY_CAM_COORD", "->v3")
    local rotation_ok, pitch, unused_yaw, heading = pcall(vise.native.call, "CAM::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    local dir_x, dir_y, dir_z = 0.0, 1.0, 0.0
    if rotation_ok and type(pitch) == "number" and type(heading) == "number" then
        local pitch_rad = math.rad(pitch)
        local heading_rad = math.rad(heading)
        local flat = math.abs(math.cos(pitch_rad))
        dir_x = -math.sin(heading_rad) * flat
        dir_y = math.cos(heading_rad) * flat
        dir_z = math.sin(pitch_rad)
    end

    local nearest: string? = nil
    local nearest_distance = 2.5
    local aimed: string? = nil
    local best_side_distance = 1.35
    local px_ok, px, py, pz = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    for index = 0, count - 1 do
        local candidate = buffer.readstring(entries, 0x28 + index * 16, 16)
        if is_valid_npc(candidate) then
            local pos_ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", candidate :: string, true)
            if pos_ok and px_ok then
                local ddx, ddy, ddz = x - px, y - py, z - pz
                local distance = math.sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
                if distance <= nearest_distance then
                    nearest = candidate
                    nearest_distance = distance
                end
                if camera_ok and type(cx) == "number" and type(cy) == "number" and type(cz) == "number" then
                    local dx, dy, dz = x - cx, y - cy, z - cz
                    local along = dx * dir_x + dy * dir_y + dz * dir_z
                    if along > 0.0 and along <= TARGET_RADIUS then
                        local sx, sy, sz = dx - dir_x * along, dy - dir_y * along, dz - dir_z * along
                        local side = math.sqrt(sx * sx + sy * sy + sz * sz)
                        if side <= best_side_distance then
                            aimed = candidate
                            best_side_distance = side
                        end
                    end
                end
            end
        end
    end
    if aimed ~= nil then
        diagnostic("target", ("camera-aim selected NPC; offset=%.2fm"):format(best_side_distance))
        return aimed
    end
    if nearest ~= nil then
        diagnostic("target", ("selected nearest NPC at %.2fm"):format(nearest_distance))
        return nearest
    end
    diagnostic("target", "no valid NPC in nearby-ped array (" .. tostring(count) .. " entries)")
    return nil
end

local function select_target(player: string): string?
    local aimed = target_from_free_aim(player)
    if aimed ~= nil then return aimed end
    local focused = target_from_nearby(player)
    if focused ~= nil then return focused end
    return target_from_vehicle_occupant(player)
end

local function restrain(cuff_now: boolean)
    diagnostic("action", "restrain requested")
    if restrained_ped ~= nil and is_valid_npc(restrained_ped) then
        toast(if cuffed_active then "NPC is already zip-cuffed. Press U to escort, F/B for a seat, or K to release." else "NPC is already detained. Press Z to zip-cuff or U to escort.")
        return
    end

    local player = player_ped()
    if player == nil then
        toast("Could not read the player ped. See the VISE log.")
        return
    end
    local target = select_target(player)
    if target == nil then
        toast("No NPC selected. Face one within reach, then try LT + A again.")
        return
    end

    local dead_ok, dead_or_error = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", target)
    if not dead_ok then
        diagnostic("restrain_error", "IS_ENTITY_DEAD failed: " .. tostring(dead_or_error))
        toast("Could not check NPC state. See the VISE log.")
        return
    end
    if dead_or_error then
        toast("That NPC cannot be restrained.")
        return
    end

    local in_vehicle_ok, in_vehicle = pcall(vise.native.call, "PED::IS_PED_IN_ANY_VEHICLE", "h,b->b", target, false)
    local already_seated = in_vehicle_ok and in_vehicle == true
    local hands_ok = true
    local hands_error = nil
    if not cuff_now and not already_seated then
        hands_ok, hands_error = pcall(
            vise.native.call,
            "TASK::TASK_HANDS_UP",
            "h,i32,h,i32,i32->",
            target,
            -1,
            player,
            -1,
            0
        )
        if not hands_ok then
            diagnostic("restrain_error", "TASK_HANDS_UP failed: " .. tostring(hands_error))
        end
    end

    if cuff_now then
        local cuff_ok, cuff_error = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target, true, true)
        if not cuff_ok then
            diagnostic("restrain_error", "SET_ENABLE_HANDCUFFS failed: " .. tostring(cuff_error))
            toast("Zip cuffs failed. See the VISE log.")
            return
        end
        if not already_seated then
            pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", target, true)
        end
    end

    restrained_ped = target
    grabbed_active = false
    seated_active = already_seated
    cuffed_active = cuff_now
    diagnostic("action_result", ("detained; zip_cuffed=%s hands_up_task=%s"):format(tostring(cuff_now), tostring(hands_ok)))
    toast(if cuff_now then "NPC zip-cuffed. Press U to escort, F/B for a seat, or K to release." else "NPC detained. Press Z to zip-cuff, U to escort, F/B for a seat, or K to release.")
end

local function zip_cuff()
    diagnostic("action", "zip-cuff requested")
    local target = restrained_ped
    if not is_valid_npc(target) then
        restrain(true)
        return
    end
    if cuffed_active then
        toast("NPC is already zip-cuffed.")
        return
    end

    local cuff_ok, cuff_error = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target :: string, true, true)
    if not cuff_ok then
        diagnostic("cuff_error", "SET_ENABLE_HANDCUFFS failed: " .. tostring(cuff_error))
        toast("Zip cuffs failed. See the VISE log.")
        return
    end
    local clear_ok, clear_error = true, nil
    if not seated_active then
        clear_ok, clear_error = pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", target :: string, true)
    end
    cuffed_active = true
    diagnostic("action_result", ("zip cuffs applied; clear_tasks=%s"):format(tostring(clear_ok)))
    if not clear_ok then
        diagnostic("cuff_error", "CLEAR_PED_TASKS failed: " .. tostring(clear_error))
    end
    toast("Zip cuffs applied. Press U to escort, choose a car seat, or K to release.")
end

local function escort()
    diagnostic("action", "grab/escort requested")
    local target = restrained_ped
    if not is_valid_npc(target) then
        restrained_ped = nil
        grabbed_active = false
        seated_active = false
        toast("No valid restrained NPC selected.")
        return
    end

    local player = player_ped()
    if player == nil then
        toast("Could not read the player ped. See the VISE log.")
        return
    end

    local in_vehicle_ok, in_vehicle = pcall(vise.native.call, "PED::IS_PED_IN_ANY_VEHICLE", "h,b->b", target :: string, false)
    if in_vehicle_ok and in_vehicle == true then
        local vehicle_ok, vehicle = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_IN", "h,b->h", target :: string, false)
        if vehicle_ok and vise.native.handle_valid(vehicle) then
            local exit_ok, exit_error = pcall(vise.native.call, "TASK::TASK_LEAVE_VEHICLE", "h,h,i32->", target :: string, vehicle, 0)
            if not exit_ok then diagnostic("escort_error", "TASK_LEAVE_VEHICLE failed: " .. tostring(exit_error)) end
        end
        seated_active = true
        toast("NPC is getting out. Once they are beside the car, choose Grab arm again.")
        return
    end
    seated_active = false

    local attach_ok, attach_error = pcall(
        vise.native.call,
        "ENTITY::ATTACH_ENTITY_TO_ENTITY",
        "h,h,i32,v3,v3,b,b,b,b,i32,b->",
        target :: string,
        player,
        0,
        ESCORT_OFFSET_X, ESCORT_OFFSET_Y, 0.0,
        0.0, 0.0, 0.0,
        false, true, false, true, 2, false
    )
    if attach_ok then
        grabbed_active = true
        seated_active = false
        local hands_ok = true
        local hands_error = nil
        if not cuffed_active then
            hands_ok, hands_error = pcall(
                vise.native.call,
                "TASK::TASK_HANDS_UP",
                "h,i32,h,i32,i32->",
                target :: string,
                -1,
                player,
                -1,
                0
            )
        end
        diagnostic("action_result", ("restrained NPC attached; zip_cuffed=%s hands_up_task=%s"):format(tostring(cuffed_active), tostring(hands_ok)))
        if not hands_ok then
            diagnostic("escort_error", "TASK_HANDS_UP during escort failed: " .. tostring(hands_error))
        end
        toast("NPC grabbed. Walk to move them; use the LT menu for more actions, or press K to release.")
    else
        diagnostic("escort_error", "ATTACH_ENTITY_TO_ENTITY failed: " .. tostring(attach_error))
        toast("Could not grab NPC. See the VISE log.")
    end
end

local function seat_in_vehicle(seat_mode: string)
    diagnostic("action", "seat NPC requested: " .. seat_mode)
    local target = restrained_ped
    if not is_valid_npc(target) then
        toast("Detain an NPC first.")
        return
    end

    local player = player_ped()
    if player == nil then
        toast("Could not read the player ped. See the VISE log.")
        return
    end

    local pos_ok, x_or_error, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not pos_ok then
        diagnostic("vehicle_error", "player position failed: " .. tostring(x_or_error))
        toast("Could not find your position. See the VISE log.")
        return
    end

    local vehicle_ok, vehicle_or_error = pcall(
        vise.native.call,
        "VEHICLE::GET_CLOSEST_VEHICLE",
        "v3,f32,u64,i32->h",
        x_or_error, y, z,
        6.0,
        0,
        70
    )
    if not vehicle_ok then
        diagnostic("vehicle_error", "GET_CLOSEST_VEHICLE failed: " .. tostring(vehicle_or_error))
        toast("Could not check nearby vehicles. See the VISE log.")
        return
    end
    local vehicle = vehicle_or_error
    if not vise.native.handle_valid(vehicle) or not target_is_near(player, vehicle, "vehicle") then
        toast("Move within 6 m of a car, then choose a seat.")
        return
    end

    local passenger_ok, passengers_or_error = pcall(
        vise.native.call,
        "VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS",
        "h->i32",
        vehicle
    )
    if not passenger_ok then
        diagnostic("vehicle_error", "GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS failed: " .. tostring(passengers_or_error))
        toast("Could not check this car's seat layout. See the VISE log.")
        return
    end
    local passenger_count = passengers_or_error
    if seat_mode == "front" and passenger_count < 1 then
        toast("This vehicle has no front passenger seat.")
        return
    end
    if (seat_mode == "back" or seat_mode == "rear_left" or seat_mode == "rear_right") and passenger_count < 3 then
        toast("This vehicle has no rear seats.")
        return
    end

    local seat_by_mode: { [string]: number } = {
        driver = -1,
        front = 0,
        rear_left = 1,
        rear_right = 2,
    }
    local seats: { number }
    if seat_mode == "back" then
        seats = { 1, 2 }
    else
        local requested_seat = seat_by_mode[seat_mode]
        if requested_seat == nil then
            toast("That seat choice is not available.")
            return
        end
        seats = { requested_seat }
    end

    local chosen_seat: number? = nil
    for _, seat in ipairs(seats) do
        local free_ok, free_or_error = pcall(
            vise.native.call,
            "VEHICLE::IS_VEHICLE_SEAT_FREE",
            "h,i32->b",
            vehicle,
            seat
        )
        if not free_ok then
            diagnostic("vehicle_error", "IS_VEHICLE_SEAT_FREE failed: " .. tostring(free_or_error))
            toast("Could not check that seat. See the VISE log.")
            return
        end
        if free_or_error then
            chosen_seat = seat
            break
        end
    end
    if chosen_seat == nil then
        toast("That seat is occupied.")
        return
    end

    if grabbed_active then
        local detach_ok, detach_error = pcall(
            vise.native.call,
            "ENTITY::DETACH_ENTITY",
            "h,b,b->",
            target :: string,
            false,
            true
        )
        if not detach_ok then
            diagnostic("vehicle_error", "detach before seating failed: " .. tostring(detach_error))
            toast("Could not let go before seating. See the VISE log.")
            return
        end
    end

    local clear_ok, clear_error = true, nil
    if not seated_active then
        clear_ok, clear_error = pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", target :: string, true)
    end
    if not clear_ok then
        diagnostic("vehicle_error", "clear tasks before seating failed: " .. tostring(clear_error))
    end

    local place_ok, place_error = pcall(
        vise.native.call,
        "PED::SET_PED_INTO_VEHICLE",
        "h,h,i32->",
        target :: string,
        vehicle,
        chosen_seat :: number
    )
    if not place_ok then
        diagnostic("vehicle_error", "SET_PED_INTO_VEHICLE failed: " .. tostring(place_error))
        toast("Could not place NPC in that seat. See the VISE log.")
        return
    end

    grabbed_active = false
    seated_active = true
    diagnostic("action_result", ("NPC placed in %s seat %d"):format(seat_mode, chosen_seat :: number))
    toast("NPC placed in the " .. seat_mode .. " seat. Press K to release restraint.")
end

local function let_go()
    local target = restrained_ped
    if not is_valid_npc(target) then toast("No valid restrained NPC selected.") return end
    local ok, err = pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", target :: string, false, true)
    if not ok then
        diagnostic("release_error", "detach after grab failed: " .. tostring(err))
        toast("Could not let go. See the VISE log.")
        return
    end
    grabbed_active = false
    seated_active = false
    toast("Let go. NPC remains detained; press LT for options.")
end

local function throw_npc(high: boolean)
    diagnostic("action", if high then "high overhand throw requested" else "low underhand throw requested")
    local target = restrained_ped
    local player = player_ped()
    if not is_valid_npc(target) then
        target = if player ~= nil then select_target(player :: string) else nil
    end
    if not is_valid_npc(target) then
        toast("Aim at or stand near an NPC, then use LT + Y (low) or LT + B (high).")
        return
    end
    if grabbed_active then pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", target :: string, false, true) end
    pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target :: string, false, false)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", target :: string, true)

    local fx, fy = 0.0, 1.0
    if player ~= nil then
        local ok, x, y = pcall(vise.native.call, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", player :: string)
        if ok and type(x) == "number" and type(y) == "number" then fx, fy = x, y end
    end
    local horizontal = if high then 13.0 else 6.0
    local vertical = if high then 11.0 else 1.8
    local fall_ok, fall_result = pcall(
        vise.native.call,
        "TASK::TASK_FALL",
        "h,i32,i32,i32->",
        target :: string,
        1800,
        if high then 1 else 0,
        0
    )
    if not fall_ok then diagnostic("throw_error", "TASK_FALL failed: " .. tostring(fall_result)) end
    local force_ok, force_result = pcall(
        vise.native.call,
        "ENTITY::APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS",
        "h,i32,f32,f32,f32,i32,b,b,b->",
        target :: string,
        1,
        fx * horizontal,
        fy * horizontal,
        vertical,
        0,
        false,
        true,
        false
    )
    if not force_ok then diagnostic("throw_error", "APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS failed: " .. tostring(force_result)) end
    local throw_summary = ("fall_task=%s force_call=%s high=%s impulse=(%.1f,%.1f,%.1f)"):format(
        tostring(fall_ok), tostring(force_ok), tostring(high), fx * horizontal, fy * horizontal, vertical
    )
    diagnostic("throw_result", throw_summary)
    if restrained_ped == target then
        restrained_ped = nil
        grabbed_active = false
        seated_active = false
        cuffed_active = false
    end
    diagnostic("action_result", ("throw high=%s force=%s"):format(tostring(high), tostring(force_ok)))
    if not force_ok and not fall_ok then
        toast("Throw failed. Fall task and force both failed; check VISE log.")
    elseif not force_ok then
        toast("NPC fell, but launch force failed. Check VISE log.")
    else
        toast(if high then "Overhand launch!" else "Underhand toss!")
    end
end

local function release()
    diagnostic("action", "release requested")
    local target = restrained_ped
    if not is_valid_npc(target) then
        restrained_ped = nil
        grabbed_active = false
        seated_active = false
        cuffed_active = false
        toast("No valid restrained NPC selected.")
        return
    end

    local detach_ok = true
    if grabbed_active then
        local ok, err = pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", target :: string, false, true)
        detach_ok = ok
        if not ok then
            diagnostic("release_error", "DETACH_ENTITY failed: " .. tostring(err))
        end
    end
    local clear_ok = true
    local clear_error = nil
    if not seated_active then
        clear_ok, clear_error = pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", target :: string, true)
    end
    local cuff_ok, cuff_error = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target :: string, false, false)
    local was_seated = seated_active
    restrained_ped = nil
    grabbed_active = false
    seated_active = false
    cuffed_active = false
    diagnostic("action_result", ("release detach=%s tasks=%s cuffs=%s seated=%s"):format(tostring(detach_ok), tostring(clear_ok), tostring(cuff_ok), tostring(was_seated)))
    if not clear_ok then
        diagnostic("release_error", "CLEAR_PED_TASKS failed: " .. tostring(clear_error))
    end
    if not cuff_ok then
        diagnostic("release_error", "SET_ENABLE_HANDCUFFS failed: " .. tostring(cuff_error))
    end
    if detach_ok and clear_ok and cuff_ok then
        toast(if was_seated then "Restraint removed; NPC remains seated." else "NPC released.")
    else
        toast("Release partly failed. See the VISE log.")
    end
end

local function pad_just_pressed(button: string): boolean
    local ok, pressed = pcall(function()
        return vise.input.pad_just_pressed(button)
    end)
    return ok and pressed == true
end

local function pad_axis(axis: string): number
    local ok, value = pcall(function()
        return vise.input.pad_axis(axis)
    end)
    if ok and type(value) == "number" then
        return value
    end
    return 0
end


local function disable_vanilla_context_controls()
    -- GTA VI context-action hashes for LT, greet and taunt.
    for _, control in ipairs({ 0xC13A6564, 0x5181713D, 0xE3BF959B }) do
        pcall(vise.native.call, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, control, true)
    end
end

local function handle_controller_combo()
    local lt_down = pad_axis("LT") >= 0.55
    if lt_down and not previous_lt_down then
        toast("LT + A grab/release | X cuffs | Y low throw | B high throw | D-pad chooses car door.")
    end
    previous_lt_down = lt_down
    if not lt_down then return end
    disable_vanilla_context_controls()
    if pad_just_pressed("A") then
        if grabbed_active then
            let_go()
        elseif is_valid_npc(restrained_ped) then
            escort()
        else
            restrain(false)
            if is_valid_npc(restrained_ped) then escort() end
        end
    elseif pad_just_pressed("X") then
        if is_valid_npc(restrained_ped) then zip_cuff() else restrain(true) end
    elseif pad_just_pressed("Y") then
        throw_npc(false)
    elseif pad_just_pressed("B") then
        throw_npc(true)
    elseif pad_just_pressed("DPAD_UP") then
        seat_in_vehicle("driver")
    elseif pad_just_pressed("DPAD_RIGHT") then
        seat_in_vehicle("front")
    elseif pad_just_pressed("DPAD_LEFT") then
        seat_in_vehicle("rear_left")
    elseif pad_just_pressed("DPAD_DOWN") then
        seat_in_vehicle("rear_right")
    end
end

local function queue_action(action: string)
    pending_action = action
end

vise.on_tick(function()
    local action = pending_action
    pending_action = nil
    if action == "restrain" then
        restrain(true)
    elseif action == "detain" then
        restrain(false)
    elseif action == "zip_cuff" then
        zip_cuff()
    elseif action == "escort" then
        escort()
    elseif action == "seat_driver" then
        seat_in_vehicle("driver")
    elseif action == "seat_front" then
        seat_in_vehicle("front")
    elseif action == "seat_back" then
        seat_in_vehicle("back")
    elseif action == "release" then
        release()
    end

    handle_controller_combo()

    if vise.input.just_pressed("J") then
        restrain(true)
    elseif vise.input.just_pressed("Z") then
        zip_cuff()
    elseif vise.input.just_pressed("U") then
        escort()
    elseif vise.input.just_pressed("F") then
        seat_in_vehicle("front")
    elseif vise.input.just_pressed("B") then
        seat_in_vehicle("back")
    elseif vise.input.just_pressed("K") then
        release()
    end
end)

vise.ui.on_menu(function()
    vise.ui.window("ManCap — NPC Control", function()
        vise.ui.text(status_text)
        vise.ui.text("Controller: LT+A grab/release, LT+X cuffs, LT+Y low throw, LT+B high throw.")
        vise.ui.text("With a grabbed NPC, LT+D-pad selects the driver, front, or rear door.")
        vise.ui.separator()
        if vise.ui.button("Detain nearby NPC (J)") then
            queue_action("restrain")
        end
        if vise.ui.button("Zip-cuff detained NPC (Z)") then
            queue_action("zip_cuff")
        end
        if vise.ui.button("Grab / escort (U)") then
            queue_action("escort")
        end
        if vise.ui.button("Seat NPC in driver seat") then
            queue_action("seat_driver")
        end
        if vise.ui.button("Seat NPC front passenger (F)") then
            queue_action("seat_front")
        end
        if vise.ui.button("Seat NPC in back (B)") then
            queue_action("seat_back")
        end
        if vise.ui.button("Release NPC (K)") then
            queue_action("release")
        end
        if grabbed_active then
            vise.ui.text("Grabbed: LT opens zip cuffs, let go, and car door options")
        elseif seated_active then
            vise.ui.text("NPC: seated in vehicle")
        elseif cuffed_active then
            vise.ui.text("NPC: zip-cuffed")
        elseif restrained_ped ~= nil then
            vise.ui.text("NPC: detained; not zip-cuffed")
        end
    end, { x = 36, y = 100, w = 390, h = 180 })
end)

vise.on_unload(function()
    diagnostic("lifecycle", "script unloading")
    if restrained_ped ~= nil and is_valid_npc(restrained_ped) then
        if grabbed_active then
            pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", restrained_ped, false, true)
        end
        if not seated_active then
            pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", restrained_ped, true)
        end
        pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", restrained_ped, false, false)
        diagnostic("lifecycle", "attempted to release NPC on unload")
    end
end)

diagnostic("lifecycle", "build=" .. BUILD_ID .. " direct LT combos, nearby-ped targeting, zip cuffs, throws, and vehicle seating loaded")
