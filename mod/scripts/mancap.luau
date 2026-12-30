--!strict
-- ManCap: restraint and physical escort prototype for VISE.
-- LT opens a contextual Grab / Throw menu; held NPCs get their own action menu.
-- Keyboard controls remain available for fallback and debugging.
-- Menu requests are queued so native calls only run from vise.on_tick.

local BUILD_ID = "0.4.1"
local status_text = "Aim near an NPC, press LT, then choose Grab or Throw."
local restrained_ped: string? = nil
local grabbed_active = false
local seated_active = false
local cuffed_active = false
local interaction_group_id: number? = nil
local fallback_context_menu_open = false
local previous_lt_down = false
local menu_mode = "root"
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
    local ok_pos, x_or_error, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not ok_pos then
        diagnostic("target_error", "player position failed: " .. tostring(x_or_error))
        return nil
    end

    local out_handle = buffer.create(16)
    local ok, found_or_error = pcall(
        vise.native.call,
        "PED::GET_CLOSEST_PED",
        "v3,f32,b,b,buf,b,b,b,b->b",
        x_or_error,
        y,
        z,
        TARGET_RADIUS,
        true,
        true,
        out_handle,
        false,
        false,
        false,
        false
    )
    if not ok then
        diagnostic("target_error", "nearby-ped native failed: " .. tostring(found_or_error))
        return nil
    end
    if not found_or_error then
        diagnostic("target", "no pedestrian within 8m")
        return nil
    end

    local target = handle_from_buffer(out_handle)
    if is_valid_npc(target) and target_is_near(player, target :: string, "nearby") then
        diagnostic("target", "selected nearest NPC within 8m")
        return target
    end
    diagnostic("target", "nearest pedestrian was not a valid non-player NPC")
    return nil
end

local function select_target(player: string): string?
    local interaction = target_from_interaction(player)
    if interaction ~= nil then
        return interaction
    end
    local aimed = target_from_free_aim(player)
    if aimed ~= nil then
        return aimed
    end
    local seated = target_from_vehicle_occupant(player)
    if seated ~= nil then
        return seated
    end
    return target_from_nearby(player)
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
        toast("No NPC found. Get within 8 m of a pedestrian, then press J; aiming is optional.")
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
        toast("Aim at an NPC nearby, then press LT and choose Throw.")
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
    pcall(vise.native.call, "PED::SET_PED_TO_RAGDOLL", "h,i32,i32,i32,b,b,b->b", target :: string, 1800, 2600, 0, false, false, false)
    -- Ragdoll supplies the body's throw motion; the impulse selects low or high arc.
    local horizontal = if high then 13.0 else 6.0
    local vertical = if high then 11.0 else 1.8
    local ok, err = pcall(
        vise.native.call, "ENTITY::APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS",
        "h,i32,f32,f32,f32,i32,b,b,b->",
        target :: string, 1, fx * horizontal, fy * horizontal, vertical, 0, false, true, false
    )
    if not ok then diagnostic("throw_error", "force native failed: " .. tostring(err)) end
    if restrained_ped == target then
        restrained_ped = nil
        grabbed_active = false
        seated_active = false
        cuffed_active = false
    end
    diagnostic("action_result", ("throw high=%s force=%s"):format(tostring(high), tostring(ok)))
    toast(if high then "Overhand launch!" else "Underhand toss!")
end

local function release()
    diagnostic("action", "release requested")
    if interaction_group_id ~= nil then
        pcall(vise.gameui.group_close, interaction_group_id)
        interaction_group_id = nil
    end
    fallback_context_menu_open = false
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


local function close_interaction_menu()
    if interaction_group_id ~= nil then pcall(vise.gameui.group_close, interaction_group_id) interaction_group_id = nil end
    fallback_context_menu_open = false
end

local function open_menu(mode: string)
    close_interaction_menu()
    menu_mode = mode
    local title = "NPC CONTROL"
    local choices: { string }
    if mode == "root" then choices = { "Grab", "Throw" }
    elseif mode == "grab" then title = "GRAB NPC" choices = { "Zip cuffs", "Grab arm" }
    elseif mode == "throw" then title = "THROW NPC" choices = { "Low throw (underhand)", "High throw (overhand)" }
    elseif mode == "held" then title = "GRABBED NPC" choices = { "Zip cuffs", "Let go", "Put in car" }
    else title = "PUT IN CAR" choices = { "Driver door", "Front passenger door", "Rear left door", "Rear right door" } end
    local ok, id = pcall(vise.gameui.group, title, choices)
    if ok and type(id) == "number" and id > 0 then
        interaction_group_id = id
        fallback_context_menu_open = false
        diagnostic("controller", "opened " .. mode .. " menu")
    else
        fallback_context_menu_open = true
        diagnostic("controller", "native menu unavailable: " .. tostring(id))
        if mode == "root" then toast("NPC: A Grab, X Throw.")
        elseif mode == "grab" then toast("Grab: A Zip cuffs, X Grab arm, B Back.")
        elseif mode == "throw" then toast("Throw: A Low underhand, X High overhand, B Back.")
        elseif mode == "held" then toast("Grabbed NPC: A Zip cuffs, X Let go, Y Put in car.")
        else toast("Car doors: A Driver, X Front, Y Rear left, B Rear right.") end
    end
end

local function execute_context_choice(choice: number)
    fallback_context_menu_open = false
    if menu_mode == "root" then
        if choice == 1 then open_menu("grab") elseif choice == 2 then open_menu("throw") end
    elseif menu_mode == "grab" then
        if choice == 1 then restrain(true)
        elseif choice == 2 then
            if not is_valid_npc(restrained_ped) then restrain(false) end
            if is_valid_npc(restrained_ped) then escort() end
        end
    elseif menu_mode == "throw" then
        if choice == 1 then throw_npc(false) elseif choice == 2 then throw_npc(true) end
    elseif menu_mode == "held" then
        if choice == 1 then zip_cuff() elseif choice == 2 then let_go() elseif choice == 3 then open_menu("car") end
    elseif menu_mode == "car" then
        if choice == 1 then seat_in_vehicle("driver")
        elseif choice == 2 then seat_in_vehicle("front")
        elseif choice == 3 then seat_in_vehicle("rear_left")
        elseif choice == 4 then seat_in_vehicle("rear_right") end
    end
end

local function open_detained_menu()
    open_menu(if grabbed_active then "held" else "root")
end

local function poll_detained_menu()
    local id = interaction_group_id
    if id == nil then return end
    local ok, choice = pcall(vise.gameui.group_poll, id)
    if not ok then
        diagnostic("controller_error", "group_poll failed: " .. tostring(choice))
        close_interaction_menu()
        fallback_context_menu_open = true
        return
    end
    if type(choice) == "number" and choice > 0 then
        close_interaction_menu()
        execute_context_choice(choice)
    end
end

local function handle_pad_context()
    if not fallback_context_menu_open then return end
    if pad_just_pressed("B") and menu_mode ~= "root" and menu_mode ~= "car" then
        open_menu(if menu_mode == "car" then "held" elseif menu_mode == "held" then "root" else "root")
        return
    end
    if menu_mode == "root" or menu_mode == "grab" or menu_mode == "throw" then
        if pad_just_pressed("A") then execute_context_choice(1) elseif pad_just_pressed("X") then execute_context_choice(2) end
    elseif menu_mode == "held" then
        if pad_just_pressed("A") then execute_context_choice(1)
        elseif pad_just_pressed("X") then execute_context_choice(2)
        elseif pad_just_pressed("Y") then execute_context_choice(3) end
    elseif menu_mode == "car" then
        if pad_just_pressed("A") then execute_context_choice(1)
        elseif pad_just_pressed("X") then execute_context_choice(2)
        elseif pad_just_pressed("Y") then execute_context_choice(3)
        elseif pad_just_pressed("DPAD_RIGHT") then execute_context_choice(4) end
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

    local lt_down = pad_axis("LT") >= 0.55
    if lt_down and not previous_lt_down then open_detained_menu() end
    previous_lt_down = lt_down

    poll_detained_menu()
    handle_pad_context()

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
    if interaction_group_id ~= nil then
        pcall(vise.gameui.group_close, interaction_group_id)
    end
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

diagnostic("lifecycle", "build=" .. BUILD_ID .. " LT Grab/Throw submenus, zip cuffs, escort, throws, and vehicle seating loaded")
