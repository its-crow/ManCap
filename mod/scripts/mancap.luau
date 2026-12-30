--!strict
-- ManCap: first restraint / escort prototype for VISE.
-- J restrains the NPC under the reticle, U makes them follow, K releases them.
-- Menu requests are queued so native calls only run from vise.on_tick.

local status_text = "Aim at an NPC, then press J to restrain."
local restrained_ped: string? = nil
local follow_active = false
local pending_action: string? = nil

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

local function is_valid_entity(entity: string?): boolean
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

local function aimed_ped(): string?
    if not vise.native.available() then
        diagnostic("target_error", "VISE native interface unavailable")
        return nil
    end

    local player_ok, player_or_error = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not player_ok then
        diagnostic("target_error", "PLAYER_PED_ID failed: " .. tostring(player_or_error))
        return nil
    end
    local player_ped = player_or_error
    if not vise.native.handle_valid(player_ped) then
        diagnostic("target_error", "PLAYER_PED_ID returned an invalid handle")
        return nil
    end

    -- GTA VI returns a 128-bit entity handle through this output pointer.
    local out_handle = buffer.create(16)
    local aim_ok, found_or_error = pcall(
        vise.native.call,
        "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT",
        "i32,buf->b",
        0,
        out_handle
    )
    if not aim_ok then
        diagnostic("target_error", "free-aim native failed: " .. tostring(found_or_error))
        return nil
    end
    if not found_or_error then
        diagnostic("target", "no entity under free aim")
        return nil
    end

    local target = buffer.tostring(out_handle)
    if #target ~= 16 or target == player_ped or not is_valid_entity(target) then
        diagnostic("target", "aimed entity was not a valid non-player pedestrian")
        return nil
    end
    diagnostic("target", "valid non-player pedestrian acquired")
    return target
end

local function restrain()
    diagnostic("action", "restrain requested")
    local target = aimed_ped()
    if target == nil then
        toast("Aim directly at a living NPC first.")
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

    local cuff_ok, cuff_error = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target, true, true)
    if not cuff_ok then
        diagnostic("restrain_error", "SET_ENABLE_HANDCUFFS failed: " .. tostring(cuff_error))
        toast("Restraint failed. See the VISE log.")
        return
    end

    restrained_ped = target
    follow_active = false
    diagnostic("action_result", "restraint native completed")
    toast("NPC restrained. Press U to escort or K to release.")
end

local function escort()
    diagnostic("action", "escort requested")
    local target = restrained_ped
    if not is_valid_entity(target) then
        restrained_ped = nil
        follow_active = false
        toast("No valid restrained NPC selected.")
        return
    end

    local player_ok, player_or_error = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not player_ok or not vise.native.handle_valid(player_or_error) then
        diagnostic("escort_error", "PLAYER_PED_ID failed or returned an invalid handle: " .. tostring(player_or_error))
        toast("Could not read the player ped. See the VISE log.")
        return
    end

    local task_ok, task_error = pcall(
        vise.native.call,
        "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY",
        "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        target :: string,
        player_or_error,
        0.0, -1.2, 0.0,
        1.0, -1, 1.0,
        false, false, false, false, false
    )
    if task_ok then
        follow_active = true
        diagnostic("action_result", "follow task submitted")
        toast("NPC is following. Press K to release.")
    else
        diagnostic("escort_error", "TASK_FOLLOW_TO_OFFSET_OF_ENTITY failed: " .. tostring(task_error))
        toast("Escort failed. See the VISE log.")
    end
end

local function release()
    diagnostic("action", "release requested")
    local target = restrained_ped
    if not is_valid_entity(target) then
        restrained_ped = nil
        follow_active = false
        toast("No valid restrained NPC selected.")
        return
    end

    local clear_ok, clear_error = pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b,b->", target :: string, false, false)
    local cuff_ok, cuff_error = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target :: string, false, false)
    restrained_ped = nil
    follow_active = false
    diagnostic("action_result", ("release tasks=%s cuffs=%s"):format(tostring(clear_ok), tostring(cuff_ok)))
    if not clear_ok then
        diagnostic("release_error", "CLEAR_PED_TASKS failed: " .. tostring(clear_error))
    end
    if not cuff_ok then
        diagnostic("release_error", "SET_ENABLE_HANDCUFFS failed: " .. tostring(cuff_error))
    end
    if clear_ok and cuff_ok then
        toast("NPC released.")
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
    elseif action == "release" then
        release()
    elseif vise.input.just_pressed("J") then
        restrain()
    elseif vise.input.just_pressed("U") then
        escort()
    elseif vise.input.just_pressed("K") then
        release()
    end
end)

vise.ui.on_menu(function()
    vise.ui.window("ManCap — NPC Control", function()
        vise.ui.text(status_text)
        vise.ui.separator()
        if vise.ui.button("Restrain aimed NPC (J)") then
            queue_action("restrain")
        end
        if vise.ui.button("Escort restrained NPC (U)") then
            queue_action("escort")
        end
        if vise.ui.button("Release NPC (K)") then
            queue_action("release")
        end
        if follow_active then
            vise.ui.text("Escort: active")
        end
    end, { x = 36, y = 100, w = 370, h = 170 })
end)

vise.on_unload(function()
    diagnostic("lifecycle", "script unloading")
    if restrained_ped ~= nil and is_valid_entity(restrained_ped) then
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b,b->", restrained_ped, false, false)
        pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", restrained_ped, false, false)
        diagnostic("lifecycle", "attempted to clear escort and restraint on unload")
    end
end)

diagnostic("lifecycle", "restraint / escort prototype loaded")
