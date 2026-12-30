--!strict
-- ManCap: restraint and physical escort prototype for VISE.
-- J restrains a nearby NPC, U grabs them, F/B seats them, K releases restraint.
-- Menu requests are queued so native calls only run from vise.on_tick.

local BUILD_ID = "0.3.1"
local status_text = "Get close to an NPC, face them, then press J."
local restrained_ped: string? = nil
local grabbed_active = false
local seated_active = false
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
    return target_from_nearby(player)
end

local function restrain()
    diagnostic("action", "restrain requested")
    if restrained_ped ~= nil and is_valid_npc(restrained_ped) then
        toast("You already have an NPC restrained. Press U to escort or K to release.")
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

    local hands_ok, hands_error = pcall(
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

    local cuff_ok, cuff_error = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target, true, true)
    if not cuff_ok then
        diagnostic("restrain_error", "SET_ENABLE_HANDCUFFS failed: " .. tostring(cuff_error))
        toast("Restraint failed. See the VISE log.")
        return
    end

    restrained_ped = target
    grabbed_active = false
    seated_active = false
    diagnostic("action_result", ("restraint applied; hands_up_task=%s"):format(tostring(hands_ok)))
    toast("NPC restrained. Press U to grab and escort, or K to release.")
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
        local hands_ok, hands_error = pcall(
            vise.native.call,
            "TASK::TASK_HANDS_UP",
            "h,i32,h,i32,i32->",
            target :: string,
            -1,
            player,
            -1,
            0
        )
        diagnostic("action_result", ("restrained NPC attached; hands_up_task=%s"):format(tostring(hands_ok)))
        if not hands_ok then
            diagnostic("escort_error", "TASK_HANDS_UP during escort failed: " .. tostring(hands_error))
        end
        toast("NPC grabbed. Walk to move them; press F or B at a car, or K to release.")
    else
        diagnostic("escort_error", "ATTACH_ENTITY_TO_ENTITY failed: " .. tostring(attach_error))
        toast("Could not grab NPC. See the VISE log.")
    end
end

local function seat_in_vehicle(seat_mode: string)
    diagnostic("action", "seat NPC requested: " .. seat_mode)
    local target = restrained_ped
    if not is_valid_npc(target) then
        toast("Restrain an NPC first with J.")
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
        toast("Move within 6 m of a car, then press F or B.")
        return
    end

    local seats = if seat_mode == "front" then { 0 } else { 1, 2 }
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
        toast(if seat_mode == "front" then "Front passenger seat is occupied." else "Both rear seats are occupied.")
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

    local clear_ok, clear_error = pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", target :: string, true)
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
    toast(if seat_mode == "front" then "NPC placed in the front passenger seat. Press K to release restraint." else "NPC placed in the back seat. Press K to release restraint.")
end

local function release()
    diagnostic("action", "release requested")
    local target = restrained_ped
    if not is_valid_npc(target) then
        restrained_ped = nil
        grabbed_active = false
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

local function queue_action(action: string)
    pending_action = action
end

vise.on_tick(function()
    local action = pending_action
    pending_action = nil
    if action == "restrain" then
        restrain()
    elseif action == "escort" then
        escort()
    elseif action == "seat_front" then
        seat_in_vehicle("front")
    elseif action == "seat_back" then
        seat_in_vehicle("back")
    elseif action == "release" then
        release()
    elseif vise.input.just_pressed("J") then
        restrain()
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
        if vise.ui.button("Restrain nearby NPC (J)") then
            queue_action("restrain")
        end
        if vise.ui.button("Grab / escort (U)") then
            queue_action("escort")
        end
        if vise.ui.button("Seat NPC front (F)") then
            queue_action("seat_front")
        end
        if vise.ui.button("Seat NPC in back (B)") then
            queue_action("seat_back")
        end
        if vise.ui.button("Release NPC (K)") then
            queue_action("release")
        end
        if grabbed_active then
            vise.ui.text("Escort: NPC is attached at your side")
        elseif seated_active then
            vise.ui.text("NPC: seated in vehicle, still restrained")
        elseif restrained_ped ~= nil then
            vise.ui.text("Restraint: applied")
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

diagnostic("lifecycle", "build=" .. BUILD_ID .. " restraint, escort, and vehicle seating loaded")
