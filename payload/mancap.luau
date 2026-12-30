--!strict
-- ManCap: first restraint / escort prototype for VISE.
-- J restrains the NPC under the reticle, U makes them follow, K releases them.

local status_text = "Aim at an NPC, then press J to restrain."
local restrained_ped: string? = nil
local follow_active = false

local function toast(message: string)
    status_text = message
    pcall(vise.gameui.notice, "toast", "MANCAP", message, nil, 3)
end

local function is_valid_entity(entity: string?): boolean
    if entity == nil or not vise.native.handle_valid(entity) then
        return false
    end
    local exists_ok, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", entity)
    if not exists_ok or not exists then
        return false
    end
    local ped_ok, is_ped = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", entity)
    if not ped_ok or not is_ped then
        return false
    end
    local player_ok, is_player = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", entity)
    return player_ok and not is_player
end

local function aimed_ped(): string?
    if not vise.native.available() then
        return nil
    end

    local player_ok, player_ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not player_ok or not vise.native.handle_valid(player_ped) then
        return nil
    end

    -- GTA VI returns a 128-bit entity handle through this output pointer.
    local out_handle = buffer.create(16)
    local aim_ok, found = pcall(
        vise.native.call,
        "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT",
        "i32,buf->b",
        0,
        out_handle
    )
    if not aim_ok or not found then
        return nil
    end

    local target = buffer.tostring(out_handle)
    if target == player_ped or not is_valid_entity(target) then
        return nil
    end
    return target
end

local function restrain()
    local target = aimed_ped()
    if target == nil then
        toast("Aim directly at a living NPC first.")
        return
    end

    local ok, alive = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", target)
    if not ok or alive then
        toast("That NPC cannot be restrained.")
        return
    end

    local cuff_ok = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target, true, true)
    if not cuff_ok then
        toast("The restraint native failed. Check the VISE log.")
        return
    end

    restrained_ped = target
    follow_active = false
    toast("NPC restrained. Press U to escort or K to release.")
end

local function escort()
    local target = restrained_ped
    if not is_valid_entity(target) then
        restrained_ped = nil
        follow_active = false
        toast("No valid restrained NPC selected.")
        return
    end

    local player_ok, player_ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not player_ok or not vise.native.handle_valid(player_ped) then
        toast("Could not read the player ped.")
        return
    end

    local task_ok = pcall(
        vise.native.call,
        "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY",
        "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        target :: string,
        player_ped,
        0.0, -1.2, 0.0,
        1.0, -1, 1.0,
        false, false, false, false, false
    )
    if task_ok then
        follow_active = true
        toast("NPC is following. Press K to release.")
    else
        toast("Escort task failed. Check the VISE log.")
    end
end

local function release()
    local target = restrained_ped
    if not is_valid_entity(target) then
        restrained_ped = nil
        follow_active = false
        toast("No valid restrained NPC selected.")
        return
    end

    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b,b->", target :: string, false, false)
    local ok = pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", target :: string, false, false)
    restrained_ped = nil
    follow_active = false
    if ok then
        toast("NPC released.")
    else
        toast("Release task failed. Check the VISE log.")
    end
end

vise.on_tick(function()
    if vise.input.just_pressed("J") then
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
            restrain()
        end
        if vise.ui.button("Escort restrained NPC (U)") then
            escort()
        end
        if vise.ui.button("Release NPC (K)") then
            release()
        end
        if follow_active then
            vise.ui.text("Escort: active")
        end
    end, { x = 36, y = 100, w = 370, h = 170 })
end)

vise.on_unload(function()
    if restrained_ped ~= nil and is_valid_entity(restrained_ped) then
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b,b->", restrained_ped, false, false)
        pcall(vise.native.call, "PED::SET_ENABLE_HANDCUFFS", "h,b,b->", restrained_ped, false, false)
    end
end)

vise.log("ManCap: restraint and escort prototype loaded")
