-- peers.lua
-- Handles peer status monitoring and click-to-foreground switching for HSBots (Hailstone)

local mq      = require('mq')
local imgui   = require('ImGui')
local actors  = require('actors')
local utils   = require('commons.utils')
local command = require('commons.commands')
local json    = require('commons.dkjson')

local config_path    = string.format('%s/peer_ui_config.json', mq.configDir)
local enduranceUsers = utils.makeSet({ "BRD", "BST", "BER", "MNK", "PAL", "RNG", "ROG", "SHD", "WAR" })
local manaUsers      = utils.makeSet({ "BRD", "BST", "CLR", "DRU", "ENC", "MAG", "NEC", "PAL", "RNG", "SHD", "SHM", "WIZ" })
local petClasses     = utils.makeSet({ "BST", "DRU", "ENC", "MAG", "NEC", "SHD", "SHM" })

local M = {}

-- Timing constants (milliseconds via mq.gettime())
local REFRESH_INTERVAL_MS  = 16
local PUBLISH_INTERVAL_MS  = 200
local STALE_DATA_TIMEOUT_S = 30
local FG_REFRESH_MS        = 16
local BG_REFRESH_MS        = 200

local lastRefreshTime = 0
local lastPublishTime = 0
local elapsed         = mq.gettime

-- State
M.peers   = {}
M.peer_list = {}
M.options = {
    sort_mode          = "Alphabetical",
    show_name          = true,
    show_hp            = true,
    show_endurance     = true,
    show_mana          = true,
    show_pethp         = true,
    show_aa            = false,
    show_tribute       = false,
    show_tribute_value = false,
    show_distance      = true,
    show_target        = true,
    show_combat        = true,
    show_casting       = true,
    show_group         = true,
    borderless         = false,
    show_player_stats  = true,
    use_class          = false,
    font_scale         = 1.0,
    filler_char        = "~ ~ ~ ~ ~",
}
M.show_aa_window     = { value = false }
M.show_sort_editor   = { value = false }
M.sort_import_status = nil

local lastPeerCount    = 0
local cachedPeerHeight = 300
local lastUpdateTime   = {}
local actor_mailbox    = nil
local MyName           = utils.safeTLO(mq.TLO.Me.CleanName, "Unknown")
local MyServer         = utils.safeTLO(mq.TLO.EverQuest.Server, "Unknown")

-- AA tracking (EZ Linux chat fallback)
local actualAAPoints = nil
local aa_said        = false

local function isEZLinuxServer()
    local serverName = utils.safeTLO(mq.TLO.EverQuest.Server, "")
    return serverName == "EZ (Linux) x4 Exp"
end

local function aaGainCallback(_, totalAmount)
    local cleanTotal = string.gsub(totalAmount or "", ",", "")
    local total = tonumber(cleanTotal)
    if total then
        actualAAPoints = total
    end
end

local function aaDisplayCallback(_, aaAmount)
    local cleanAmount = string.gsub(aaAmount or "", ",", "")
    local points = tonumber(cleanAmount)
    if points then
        actualAAPoints = points
        print(string.format("[HSBots] Captured actual AA points: %s", aaAmount))
    end
end

local function getActualAAPoints()
    if isEZLinuxServer() and actualAAPoints then
        return actualAAPoints
    end
    return utils.safeTLO(mq.TLO.Me.AAPoints, 0)
end

local function normalizeAAPoints(value)
    if type(value) == "number" then
        return value
    end
    if type(value) == "string" then
        local cleaned = value:gsub(",", "")
        local parsed = tonumber(cleaned)
        if parsed then
            return parsed
        end
    end
    return 0
end

local function requestAAUpdate()
    if not isEZLinuxServer() or aa_said then
        return
    end
    mq.cmd('/say #AA')
    aa_said = true
end

local function formatNumberWithCommas(num)
    if not num or num == 0 then return "0" end
    local formatted = tostring(math.floor(num))
    local k
    while true do
        formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", '%1,%2')
        if k == 0 then break end
    end
    return formatted
end

local function read_all_config()
    local file = io.open(config_path, "r")
    if not file then
        return {}
    end
    local content = file:read("*a")
    file:close()
    local parsed = json.decode(content)
    if type(parsed) ~= "table" then
        return {}
    end
    return parsed
end

local function get_saved_character_names()
    local all_config = read_all_config()
    local names = {}
    for charName, options in pairs(all_config) do
        if type(charName) == "string" and type(options) == "table" and charName ~= MyName then
            table.insert(names, charName)
        end
    end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    return names
end

local function clone_custom_order(custom_order)
    local copied = {}
    if type(custom_order) ~= "table" then
        return copied
    end
    for _, entry in ipairs(custom_order) do
        if type(entry) == "table" then
            local copied_entry = {}
            for key, value in pairs(entry) do
                copied_entry[key] = value
            end
            table.insert(copied, copied_entry)
        end
    end
    return copied
end

local function clone_options_table(source)
    local copied = {}
    if type(source) ~= "table" then
        return copied
    end
    for key, value in pairs(source) do
        if type(value) == "table" then
            if key == "custom_order" then
                copied[key] = clone_custom_order(value)
            else
                local nested = {}
                for nested_key, nested_value in pairs(value) do
                    nested[nested_key] = nested_value
                end
                copied[key] = nested
            end
        else
            copied[key] = value
        end
    end
    return copied
end

local function import_profile_from_character(source_name)
    source_name = type(source_name) == "string" and source_name:match("^%s*(.-)%s*$") or nil
    if not source_name or source_name == "" then
        return false, "Usage: /peerui importprofile <character>"
    end
    if source_name == MyName then
        return false, "Source character must be different from the current character."
    end

    local all_config = read_all_config()
    local source_options = all_config[source_name]
    if type(source_options) ~= "table" then
        return false, string.format("No saved peer UI config found for '%s'.", source_name)
    end

    local merged_options = clone_options_table(M.options)
    local imported_options = clone_options_table(source_options)
    for key, value in pairs(imported_options) do
        merged_options[key] = value
    end

    M.options = merged_options
    M.save_config()

    local imported_entries = #(M.options.custom_order or {})
    return true, string.format("Imported full peer UI from %s (%d custom entries, mode: %s).",
        source_name, imported_entries, M.options.sort_mode or "Alphabetical")
end

local function set_sort_import_status(message, is_error)
    M.sort_import_status = {
        text = message,
        is_error = is_error == true,
        timestamp = os.time(),
    }
end

local function getHealthColor(percent)
    percent = percent or 0
    if percent < 35 then
        return ImVec4(1, 0, 0, 1)
    elseif percent < 75 then
        return ImVec4(1, 1, 0, 1)
    end
    return ImVec4(0, 1, 0, 1)
end

local function getEnduranceColor(percent)
    percent = percent or 0
    if percent < 35 then
        return ImVec4(0.5, 0.5, 0, 1)
    elseif percent < 75 then
        return ImVec4(1, 1, 0, 1)
    end
    return ImVec4(1, 0.7, 0.5, 1)
end

local function getManaColor(percent)
    percent = percent or 0
    if percent < 35 then
        return ImVec4(0.5, 0.5, 0, 1)
    elseif percent < 75 then
        return ImVec4(1, 1, 0, 1)
    end
    return ImVec4(0.678, 0.847, 0.902, 1)
end

local function get_groupstatus_text(peerName)
    if peerName == MyName then
        return "F1"
    end

    local groupMembers = utils.safeTLO(mq.TLO.Group.Members, 0)
    if groupMembers > 0 then
        local groupMember = mq.TLO.Group.Member(peerName)
        if groupMember and groupMember() then
            return "F" .. ((groupMember.Index() or 0) + 1)
        end
    end

    local raidMembers = utils.safeTLO(mq.TLO.Raid.Members, 0)
    if raidMembers > 0 then
        local raidMember = mq.TLO.Raid.Member(peerName)
        if raidMember and raidMember() then
            return "G" .. (raidMember.Group() or 0)
        end
    end

    return "X"
end

local function publishHealthStatus()
    local now = elapsed()
    if now - lastPublishTime < PUBLISH_INTERVAL_MS then
        return
    end
    if not actor_mailbox then
        return
    end

    requestAAUpdate()

    local status = {
        name           = MyName,
        server         = MyServer,
        hp             = utils.safeTLO(mq.TLO.Me.PctHPs, 0),
        endurance      = utils.safeTLO(mq.TLO.Me.PctEndurance, 0),
        mana           = utils.safeTLO(mq.TLO.Me.PctMana, 0),
        pethp          = utils.safeTLO(mq.TLO.Me.Pet.PctHPs, 0),
        tribute_active = utils.safeTLO(mq.TLO.Me.TributeActive, false),
        current_favor  = utils.safeTLO(mq.TLO.Me.CurrentFavor, 0),
        zone           = utils.safeTLO(mq.TLO.Zone.ShortName, "unknown"),
        distance       = 0,
        aa             = normalizeAAPoints(getActualAAPoints()),
        target         = utils.safeTLO(mq.TLO.Target.CleanName, "None"),
        combat_state   = utils.safeTLO(mq.TLO.Me.Combat, false) == true,
        casting        = utils.safeTLO(mq.TLO.Me.Casting, "None"),
        class          = utils.safeTLO(mq.TLO.Me.Class.ShortName, "Unknown"),
    }
    actor_mailbox:send({ mailbox = 'peer_status' }, status)
    lastPublishTime = now
end

local function peer_message_handler(message)
    local content = message()
    if not content or type(content) ~= 'table' then
        return
    end
    if not content.name or not content.server then
        return
    end
    local id = content.server .. "_" .. content.name
    if id == MyServer .. "_" .. MyName then return end
    local currentTime = os.time()
    M.peers[id] = {
        id             = id,
        name           = content.name,
        server         = content.server,
        hp             = content.hp or 0,
        endurance      = content.endurance or 0,
        mana           = content.mana or 0,
        pethp          = content.pethp or 0,
        tribute_active = (content.tribute_active == true or content.tribute_active == "TRUE"),
        current_favor  = content.current_favor or 0,
        zone           = content.zone or "unknown",
        aa             = normalizeAAPoints(content.aa),
        target         = content.target or "None",
        combat_state   = (content.combat_state == true or content.combat_state == "TRUE"),
        casting        = content.casting or "None",
        last_update    = currentTime,
        distance       = 0,
        inSameZone     = false,
        class          = content.class or "Unknown",
    }
    lastUpdateTime[id] = currentTime
end

local function cleanupPeers()
    local currentTime = os.time()
    local idsToRemove = {}
    for id, data in pairs(M.peers) do
        if os.difftime(currentTime, data.last_update) > STALE_DATA_TIMEOUT_S then
            table.insert(idsToRemove, id)
        end
    end
    for _, id in ipairs(idsToRemove) do
        M.peers[id] = nil
        lastUpdateTime[id] = nil
    end
end

local function refreshPeers()
    local new_peer_list = {}
    local currentTime = os.time()
    local myCurrentZone = utils.safeTLO(mq.TLO.Zone.ShortName, "unknown")
    local myID = utils.safeTLO(mq.TLO.Me.ID, 0)
    local my_entry_id = MyServer .. "_" .. MyName

    -- Always keep self entry updated
    M.peers[my_entry_id] = {
        id             = my_entry_id,
        name           = MyName,
        server         = MyServer,
        hp             = utils.safeTLO(mq.TLO.Me.PctHPs, 0),
        endurance      = utils.safeTLO(mq.TLO.Me.PctEndurance, 0),
        mana           = utils.safeTLO(mq.TLO.Me.PctMana, 0),
        pethp          = utils.safeTLO(mq.TLO.Me.Pet.PctHPs, 0),
        tribute_active = utils.safeTLO(mq.TLO.Me.TributeActive, false),
        current_favor  = utils.safeTLO(mq.TLO.Me.CurrentFavor, 0),
        zone           = myCurrentZone,
        aa             = normalizeAAPoints(getActualAAPoints()),
        target         = utils.safeTLO(mq.TLO.Target.CleanName, "None"),
        combat_state   = utils.safeTLO(mq.TLO.Me.Combat, false) == true,
        casting        = utils.safeTLO(mq.TLO.Me.Casting, "None"),
        last_update    = currentTime,
        distance       = 0,
        inSameZone     = true,
        class          = utils.safeTLO(mq.TLO.Me.Class.ShortName, "Unknown"),
    }
    table.insert(new_peer_list, M.peers[my_entry_id])

    for id, data in pairs(M.peers) do
        data.group_status = get_groupstatus_text(data.name)
        if id ~= my_entry_id and os.difftime(currentTime, data.last_update) <= STALE_DATA_TIMEOUT_S then
            data.inSameZone = (data.zone == myCurrentZone)
            if data.inSameZone then
                local spawn = mq.TLO.Spawn(string.format('pc "%s"', data.name))
                if spawn and spawn() and spawn.ID() and spawn.ID() ~= myID then
                    data.distance = spawn.Distance3D() or 9999
                else
                    data.distance = 9999
                end
            else
                data.distance = 9999
            end
            table.insert(new_peer_list, data)
        end
    end

    -- Sorting
    if M.options.sort_mode == "Alphabetical" then
        table.sort(new_peer_list, function(a, b) return (a.name or ""):lower() < (b.name or ""):lower() end)
    elseif M.options.sort_mode == "HP" then
        table.sort(new_peer_list, function(a, b) return (a.hp or 0) < (b.hp or 0) end)
    elseif M.options.sort_mode == "Distance" then
        table.sort(new_peer_list, function(a, b) return (a.distance or 9999) < (b.distance or 9999) end)
    elseif M.options.sort_mode == "Class" then
        table.sort(new_peer_list, function(a, b)
            local class_a = a.class or "Unknown"
            local class_b = b.class or "Unknown"
            if class_a:lower() == class_b:lower() then
                return (a.name or ""):lower() < (b.name or ""):lower()
            end
            return class_a:lower() < class_b:lower()
        end)
    elseif M.options.sort_mode == "Group" then
        table.sort(new_peer_list, function(a, b) return (a.group_status or "X"):lower() < (b.group_status or "X"):lower() end)
    elseif M.options.sort_mode == "Custom" then
        local custom_order = M.options.custom_order or {}
        local id_to_peer = {}
        for _, p in ipairs(new_peer_list) do id_to_peer[p.id] = p end
        new_peer_list = {}
        for _, entry in ipairs(custom_order) do
            if entry.type == "filler" then
                table.insert(new_peer_list, {
                    type        = "filler",
                    filler_text = entry.filler_text or M.options.filler_char,
                })
            else
                local peer = id_to_peer[entry.id]
                if peer then table.insert(new_peer_list, peer) end
            end
        end
    end

    M.peer_list = new_peer_list

    local num_peer_rows = #M.peer_list
    local num_class_title_rows = 0
    if M.options.sort_mode == "Class" and num_peer_rows > 0 then
        local distinct_classes = {}
        for _, peer_entry in ipairs(M.peer_list) do
            distinct_classes[peer_entry.class or "Unknown"] = true
        end
        for _ in pairs(distinct_classes) do
            num_class_title_rows = num_class_title_rows + 1
        end
    end

    local font_scale = math.max(0.5, tonumber(M.options.font_scale) or 1.0)
    local _, base_line_h = imgui.CalcTextSize("Ay")
    local line_h = (base_line_h and base_line_h > 0) and base_line_h or 15
    local single_data_row_height = (line_h * font_scale) + 6
    local table_header_height = single_data_row_height + 4
    local calculated_height = 0
    if num_peer_rows > 0 or num_class_title_rows > 0 then
        calculated_height = table_header_height + ((num_peer_rows + num_class_title_rows) * single_data_row_height) + 8
    end
    cachedPeerHeight = math.max(table_header_height, calculated_height)
    lastPeerCount = num_peer_rows

    cleanupPeers()
end

-- Switcher Actions (via Hailstone actors + /foreground, no /dex required)
local function switchTo(peer)
    if peer and peer.name and peer.name ~= MyName then
        print(string.format("[HSBots] Switching to: %s", peer.name))
        command.foreground(peer.name, peer.server)
    end
end

local function targetCharacter(name)
    if name and type(name) == 'string' and name ~= MyName then
        print(string.format("[HSBots] Targeting: %s", name))
        mq.cmdf('/target pc "%s"', name)
    end
end

function M.draw_peer_list()
    local column_count = 0
    local first_column_is_name_or_class = false
    if M.options.show_name or M.options.use_class then
        column_count = column_count + 1
        first_column_is_name_or_class = true
    end
    if M.options.show_hp then column_count = column_count + 1 end
    if M.options.show_endurance then column_count = column_count + 1 end
    if M.options.show_mana then column_count = column_count + 1 end
    if M.options.show_pethp then column_count = column_count + 1 end
    if M.options.show_aa then column_count = column_count + 1 end
    if M.options.show_tribute then column_count = column_count + 1 end
    if M.options.show_tribute_value then column_count = column_count + 1 end
    if M.options.show_distance then column_count = column_count + 1 end
    if M.options.show_target then column_count = column_count + 1 end
    if M.options.show_combat then column_count = column_count + 1 end
    if M.options.show_casting then column_count = column_count + 1 end
    if M.options.show_group then column_count = column_count + 1 end

    if column_count == 0 then
        imgui.Text("No columns selected for Peer Switcher.")
        return
    end

    local tableFlags = bit32.bor(
        ImGuiTableFlags.Reorderable,
        ImGuiTableFlags.Resizable,
        ImGuiTableFlags.Borders,
        ImGuiTableFlags.RowBg,
        ImGuiTableFlags.ScrollY,
        ImGuiTableFlags.NoHostExtendX
    )

    if not imgui.BeginTable("##PeerTableUnified", column_count, tableFlags) then
        return
    end

    if first_column_is_name_or_class then
        local header_text = (M.options.sort_mode ~= "Class" and M.options.use_class) and "Class" or "Name"
        imgui.TableSetupColumn(header_text, ImGuiTableColumnFlags.WidthFixed, 120)
    end
    if M.options.show_hp then imgui.TableSetupColumn("HP", ImGuiTableColumnFlags.WidthFixed, 45) end
    if M.options.show_endurance then imgui.TableSetupColumn("End", ImGuiTableColumnFlags.WidthFixed, 45) end
    if M.options.show_mana then imgui.TableSetupColumn("Mana", ImGuiTableColumnFlags.WidthFixed, 45) end
    if M.options.show_pethp then imgui.TableSetupColumn("PetHP", ImGuiTableColumnFlags.WidthFixed, 45) end
    if M.options.show_aa then imgui.TableSetupColumn("AA", ImGuiTableColumnFlags.WidthFixed, 90) end
    if M.options.show_tribute then imgui.TableSetupColumn("Tribute", ImGuiTableColumnFlags.WidthFixed, 55) end
    if M.options.show_tribute_value then imgui.TableSetupColumn("Favor", ImGuiTableColumnFlags.WidthFixed, 85) end
    if M.options.show_distance then imgui.TableSetupColumn("Dist", ImGuiTableColumnFlags.WidthFixed, 45) end
    if M.options.show_target then imgui.TableSetupColumn("Target", ImGuiTableColumnFlags.WidthFixed, 100) end
    if M.options.show_combat then imgui.TableSetupColumn("Combat", ImGuiTableColumnFlags.WidthFixed, 65) end
    if M.options.show_casting then imgui.TableSetupColumn("Casting", ImGuiTableColumnFlags.WidthFixed, 100) end
    if M.options.show_group then imgui.TableSetupColumn("Group", ImGuiTableColumnFlags.WidthFixed, 45) end
    imgui.TableHeadersRow()

    local current_drawn_class = nil

    for _, peer in ipairs(M.peer_list) do
        if M.options.sort_mode == "Class" and peer.type ~= "filler" and (peer.class or "Unknown") ~= current_drawn_class then
            current_drawn_class = peer.class or "Unknown"
            imgui.TableNextRow()
            imgui.TableNextColumn()
            imgui.PushStyleColor(ImGuiCol.Text, ImVec4(1.0, 0.75, 0.3, 1.0))
            imgui.Text(current_drawn_class)
            imgui.PopStyleColor()
            for _ = 2, column_count do
                imgui.TableNextColumn()
                imgui.Text("")
            end
        end

        if peer.type == "filler" then
            imgui.TableNextRow()
            imgui.TableNextColumn()
            imgui.PushStyleColor(ImGuiCol.Text, ImVec4(0.4, 0.6, 0.9, 0.65))
            imgui.Text(peer.filler_text or M.options.filler_char)
            imgui.PopStyleColor()
            for _ = 2, column_count do
                imgui.TableNextColumn()
                imgui.Text("")
            end
        else
            imgui.TableNextRow()

            if first_column_is_name_or_class then
                imgui.TableNextColumn()
                local isSelf = (peer.name == MyName and peer.server == MyServer)
                local zoneColor = peer.inSameZone and ImVec4(0.8, 1, 0.8, 1) or ImVec4(1, 0.7, 0.7, 1)
                if isSelf then zoneColor = ImVec4(1, 1, 0.7, 1) end
                imgui.PushStyleColor(ImGuiCol.Text, zoneColor)

                local displayValue = (M.options.sort_mode ~= "Class" and M.options.use_class)
                    and (peer.class or "Unknown") or peer.name
                local uniqueLabel = string.format("%s##%s_peer", displayValue, peer.id)

                if imgui.Selectable(uniqueLabel, false, ImGuiSelectableFlags.SpanAllColumns) then
                    if not isSelf then switchTo(peer) end
                end
                imgui.PopStyleColor()

                if imgui.IsItemHovered() then
                    imgui.BeginTooltip()
                    imgui.Text("Name : %s", peer.name)
                    imgui.Text("Class: %s", peer.class or "Unknown")
                    imgui.Text("Zone : %s", peer.zone or "Unknown")
                    if not isSelf then
                        imgui.Text("Left-click : Switch to %s", peer.name)
                        imgui.Text("Right-click: Actions menu")
                    end
                    imgui.EndTooltip()
                end

                if imgui.BeginPopupContextItem(string.format("##PeerContext_%s", peer.id)) then
                    imgui.Text(peer.name)
                    imgui.Separator()

                    if isSelf then
                        if imgui.MenuItem("Follow Me") then
                            command.broadcast('/target id ' .. tostring(utils.safeTLO(mq.TLO.Me.ID, 0)))
                            command.broadcast('/afollow on')
                        end
                        if imgui.MenuItem("Follow Off") then
                            command.broadcast('/afollow off')
                        end
                        imgui.Separator()
                        if imgui.MenuItem("Come to Me") then
                            command.broadcast(string.format('/nav spawn "%s"', peer.name))
                        end
                        if imgui.MenuItem("Stop Navigation") then
                            command.broadcast('/nav stop')
                        end
                        imgui.Separator()
                        if imgui.MenuItem("Camp Here") then
                            command.broadcast('/makecamp on')
                            mq.cmd('/makecamp on')
                        end
                        if imgui.MenuItem("Camp Off") then
                            command.broadcast('/makecamp off')
                            mq.cmd('/makecamp off')
                        end
                    else
                        if imgui.MenuItem("Switch To (Foreground)") then
                            switchTo(peer)
                        end
                        if imgui.MenuItem("Target") then
                            targetCharacter(peer.name)
                        end
                        imgui.Separator()
                        if imgui.MenuItem("Invite to Group") then
                            mq.cmdf('/invite %s', peer.name)
                        end
                        if imgui.MenuItem("Invite to Raid") then
                            mq.cmdf('/raidinvite %s', peer.name)
                        end
                        imgui.Separator()
                        if imgui.MenuItem("Set as Main Tank") then
                            mq.cmdf('/grouproles set %s 1', peer.name)
                        end
                        if imgui.MenuItem("Set as Main Assist") then
                            mq.cmdf('/grouproles set %s 2', peer.name)
                        end
                        if imgui.MenuItem("Set as Puller") then
                            mq.cmdf('/grouproles set %s 3', peer.name)
                        end
                        if imgui.MenuItem("Remove Group Role") then
                            mq.cmdf('/grouproles unset %s', peer.name)
                        end
                    end
                    imgui.EndPopup()
                end
            end

            if M.options.show_hp then
                imgui.TableNextColumn()
                imgui.PushStyleColor(ImGuiCol.Text, getHealthColor(peer.hp))
                imgui.Text("%.0f%%", peer.hp or 0)
                imgui.PopStyleColor()
            end

            if M.options.show_endurance then
                imgui.TableNextColumn()
                local usesEndurance = enduranceUsers:contains(peer.class)
                imgui.PushStyleColor(ImGuiCol.Text, getEnduranceColor(usesEndurance and peer.endurance or 999))
                imgui.Text(usesEndurance and string.format("%.0f%%", peer.endurance or 0) or "")
                imgui.PopStyleColor()
            end

            if M.options.show_mana then
                imgui.TableNextColumn()
                local usesMana = manaUsers:contains(peer.class)
                imgui.PushStyleColor(ImGuiCol.Text, getManaColor(usesMana and peer.mana or 999))
                imgui.Text(usesMana and string.format("%.0f%%", peer.mana or 0) or "")
                imgui.PopStyleColor()
            end

            if M.options.show_pethp then
                imgui.TableNextColumn()
                local petClass = petClasses:contains(peer.class)
                local hpColor = (peer.pethp or 0) > 0 and getHealthColor(peer.pethp) or ImVec4(0.7, 0.7, 0.7, 1)
                imgui.PushStyleColor(ImGuiCol.Text, hpColor)
                imgui.Text(petClass and string.format("%.0f%%", peer.pethp or 0) or "")
                imgui.PopStyleColor()
            end

            if M.options.show_aa then
                imgui.TableNextColumn()
                imgui.PushStyleColor(ImGuiCol.Text, ImVec4(0.7, 0.9, 1.0, 1.0))
                imgui.Text(formatNumberWithCommas(normalizeAAPoints(peer.aa)))
                imgui.PopStyleColor()
            end

            if M.options.show_tribute then
                imgui.TableNextColumn()
                local on = peer.tribute_active == true
                imgui.PushStyleColor(ImGuiCol.Text, on and ImVec4(0.6, 1.0, 0.6, 1.0) or ImVec4(0.7, 0.7, 0.7, 1.0))
                imgui.Text(on and "On" or "Off")
                imgui.PopStyleColor()
            end

            if M.options.show_tribute_value then
                imgui.TableNextColumn()
                imgui.Text(formatNumberWithCommas(tonumber(peer.current_favor or 0) or 0))
            end

            if M.options.show_distance then
                imgui.TableNextColumn()
                local distance = peer.distance or 0
                local distText
                local distColor
                if not peer.inSameZone then
                    distText = "MIA"
                    distColor = ImVec4(1, 0.6, 0.6, 1)
                elseif distance >= 9999 then
                    distText = "???"
                    distColor = ImVec4(1, 1, 0.6, 1)
                else
                    distText = string.format("%.0f", distance)
                    if distance < 20 then
                        distColor = ImVec4(0.6, 1, 0.6, 1)
                    elseif distance < 100 then
                        distColor = ImVec4(0.8, 0.8, 0.8, 1)
                    elseif distance < 175 then
                        distColor = ImVec4(1, 0.8, 0.6, 1)
                    else
                        distColor = ImVec4(1, 0.6, 0.6, 1)
                    end
                end
                imgui.PushStyleColor(ImGuiCol.Text, distColor)
                imgui.Text(distText)
                imgui.PopStyleColor()
            end

            if M.options.show_target then
                imgui.TableNextColumn()
                local targetColor
                if not M.options.show_combat and peer.combat_state then
                    targetColor = ImVec4(1, 0, 0, 1)
                else
                    targetColor = (peer.target == "None") and ImVec4(0.7, 0.7, 0.7, 1) or ImVec4(1, 1, 1, 1)
                end
                imgui.PushStyleColor(ImGuiCol.Text, targetColor)
                imgui.Text(peer.target or "None")
                imgui.PopStyleColor()
            end

            if M.options.show_combat then
                imgui.TableNextColumn()
                local combatText = peer.combat_state and "Fighting" or "Idle"
                local combatColor = peer.combat_state and ImVec4(1, 0.7, 0.7, 1) or ImVec4(1, 1, 0.7, 1)
                imgui.PushStyleColor(ImGuiCol.Text, combatColor)
                imgui.Text(combatText)
                imgui.PopStyleColor()
            end

            if M.options.show_casting then
                imgui.TableNextColumn()
                local casting = peer.casting or "None"
                local castingColor = (casting == "None" or casting == "") and ImVec4(0.7, 0.7, 0.7, 1) or ImVec4(0.8, 0.8, 1, 1)
                imgui.PushStyleColor(ImGuiCol.Text, castingColor)
                imgui.Text(casting)
                imgui.PopStyleColor()
            end

            if M.options.show_group then
                imgui.TableNextColumn()
                local statusText = peer.group_status or "X"
                local statusColor = (statusText == "X") and ImVec4(1, 0.7, 0.7, 1) or ImVec4(0.8, 0.8, 1, 1)
                imgui.PushStyleColor(ImGuiCol.Text, statusColor)
                imgui.Text(statusText)
                imgui.PopStyleColor()
            end
        end
    end

    imgui.EndTable()
end

function M.draw_aa_window()
    if not M.show_aa_window.value then return end

    imgui.SetNextWindowSize(ImVec2(400, 500), ImGuiCond.FirstUseEver)
    local visible, open = imgui.Begin("Peer AA Totals", M.show_aa_window.value, ImGuiWindowFlags.NoCollapse)
    M.show_aa_window.value = open

    if visible then
        if imgui.Button("Close") then
            M.show_aa_window.value = false
        end
        imgui.SameLine()
        imgui.TextDisabled("(" .. #M.peer_list .. " peers)")
        imgui.Separator()

        local aa_list = {}
        for _, p in ipairs(M.peer_list) do
            if p.type ~= "filler" then
                table.insert(aa_list, p)
            end
        end
        table.sort(aa_list, function(a, b)
            return (a.name or "Unknown"):lower() < (b.name or "Unknown"):lower()
        end)

        local total_aa = 0
        for _, peer in ipairs(aa_list) do
            total_aa = total_aa + (peer.aa or 0)
        end
        local avg_aa = math.floor(total_aa / math.max(1, #aa_list))

        imgui.Text("Total AA: " .. formatNumberWithCommas(total_aa))
        imgui.Text("Average AA: " .. formatNumberWithCommas(avg_aa))
        imgui.Separator()

        local _, line_h = imgui.CalcTextSize("Ay")
        local row_height = ((line_h and line_h > 0) and line_h or 15) + 6
        local table_height = math.min(#aa_list * row_height + 28, 400)

        local tableFlags = bit32.bor(
            ImGuiTableFlags.Borders,
            ImGuiTableFlags.RowBg,
            ImGuiTableFlags.ScrollY,
            ImGuiTableFlags.SizingFixedFit
        )
        if imgui.BeginTable("PeerAATable", 3, tableFlags, ImVec2(0, table_height)) then
            imgui.TableSetupColumn("Name", ImGuiTableColumnFlags.WidthStretch)
            imgui.TableSetupColumn("AA Points", ImGuiTableColumnFlags.WidthFixed, 90)
            imgui.TableSetupColumn("", ImGuiTableColumnFlags.WidthFixed, 60)
            imgui.TableHeadersRow()

            for _, peer in ipairs(aa_list) do
                imgui.TableNextRow()
                local aa_val = peer.aa or 0
                local isSelf = (peer.name == MyName and peer.server == MyServer)

                imgui.TableNextColumn()
                if isSelf then imgui.PushStyleColor(ImGuiCol.Text, ImVec4(1, 1, 0.7, 1)) end
                imgui.Text(peer.name or "Unknown")
                if isSelf then imgui.PopStyleColor() end

                imgui.TableNextColumn()
                imgui.PushStyleColor(ImGuiCol.Text, ImVec4(0.7, 0.9, 1.0, 1.0))
                imgui.Text(formatNumberWithCommas(aa_val))
                imgui.PopStyleColor()

                imgui.TableNextColumn()
                local suffix = ""
                if aa_val >= 1000000 then
                    suffix = string.format("(%.1fM)", aa_val / 1000000)
                elseif aa_val >= 1000 then
                    suffix = string.format("(%.1fK)", aa_val / 1000)
                end
                if suffix ~= "" then
                    imgui.PushStyleColor(ImGuiCol.Text, ImVec4(0.3, 1.0, 0.3, 1.0))
                    imgui.Text(suffix)
                    imgui.PopStyleColor()
                end
            end
            imgui.EndTable()
        end
    end

    imgui.End()
end

function M.draw_sort_editor()
    if not M.show_sort_editor or not M.show_sort_editor.value then return end
    M.options.custom_order = M.options.custom_order or {}

    imgui.SetNextWindowSize(ImVec2(320, 420), ImGuiCond.FirstUseEver)
    local visible, open = imgui.Begin("Edit Peer Sort Order", M.show_sort_editor.value, ImGuiWindowFlags.NoCollapse)
    M.show_sort_editor.value = open

    if visible then
        imgui.Text("Custom Sort Order:")
        imgui.Separator()

        local saved_characters = get_saved_character_names()
        if #saved_characters > 0 then
            imgui.Text("Import Saved Peer UI:")
            for _, charName in ipairs(saved_characters) do
                imgui.PushID("import_sort_" .. charName)
                if imgui.SmallButton(charName) then
                    local ok, message = import_profile_from_character(charName)
                    set_sort_import_status(message, not ok)
                end
                imgui.PopID()
                imgui.SameLine()
            end
            imgui.NewLine()
            imgui.Separator()
        end

        if M.sort_import_status and M.sort_import_status.text then
            local statusColor = M.sort_import_status.is_error and ImVec4(1.0, 0.4, 0.4, 1.0) or ImVec4(0.4, 1.0, 0.4, 1.0)
            imgui.PushStyleColor(ImGuiCol.Text, statusColor)
            imgui.TextWrapped(M.sort_import_status.text)
            imgui.PopStyleColor()
            imgui.Separator()
        end

        if imgui.BeginTable("##SortEditorTable", 2, ImGuiTableFlags.None) then
            imgui.TableSetupColumn("Entry", ImGuiTableColumnFlags.WidthStretch)
            imgui.TableSetupColumn("Actions", ImGuiTableColumnFlags.WidthFixed, 90)

            local remove_idx = nil
            local i = 1
            while i <= #M.options.custom_order do
                local entry = M.options.custom_order[i]
                imgui.TableNextRow()
                imgui.PushID(i)

                imgui.TableNextColumn()
                if entry.type == "filler" then
                    entry.filler_text = entry.filler_text or M.options.filler_char
                    local new_text, changed = imgui.InputText("##fillertext_" .. i, entry.filler_text)
                    if changed then
                        entry.filler_text = new_text
                    end
                else
                    imgui.Text(M.peers[entry.id] and M.peers[entry.id].name or entry.id)
                end

                imgui.TableNextColumn()
                if imgui.SmallButton("^") and i > 1 then
                    M.options.custom_order[i], M.options.custom_order[i - 1] = M.options.custom_order[i - 1], M.options.custom_order[i]
                end
                imgui.SameLine()
                if imgui.SmallButton("v") and i < #M.options.custom_order then
                    M.options.custom_order[i], M.options.custom_order[i + 1] = M.options.custom_order[i + 1], M.options.custom_order[i]
                end
                imgui.SameLine()
                if imgui.SmallButton("X") then
                    remove_idx = i
                end

                imgui.PopID()
                i = i + 1
            end

            if remove_idx then
                table.remove(M.options.custom_order, remove_idx)
            end

            imgui.EndTable()
        end

        local new_filler, changed = imgui.InputText("Filler Characters", M.options.filler_char)
        if changed then
            M.options.filler_char = new_filler
        end

        imgui.Separator()
        imgui.Text("Add Peer/Filler Row:")

        for id, peer in pairs(M.peers) do
            local in_order = false
            for _, entry in ipairs(M.options.custom_order) do
                if entry.id == id then
                    in_order = true
                    break
                end
            end
            if not in_order then
                imgui.PushID(id)
                if imgui.SmallButton(peer.name) then
                    table.insert(M.options.custom_order, { id = id })
                end
                imgui.PopID()
                imgui.SameLine()
            end
        end

        if imgui.SmallButton("+ Add Filler Row") then
            table.insert(M.options.custom_order, {
                type = "filler",
                filler_text = M.options.filler_char,
            })
        end

        imgui.Separator()
        if imgui.Button("Save") then
            M.save_config()
            M.show_sort_editor.value = false
            M.options.sort_mode = "Custom"
        end
        imgui.SameLine()
        if imgui.Button("Cancel") then
            M.show_sort_editor.value = false
        end
    end

    imgui.End()
end

local function get_target_refresh_interval()
    return utils.safeTLO(mq.TLO.EverQuest.Foreground, false) == true and FG_REFRESH_MS or BG_REFRESH_MS
end

function M.load_config()
    local parsed = read_all_config()
    if parsed and parsed[MyName] then
        for k, v in pairs(parsed[MyName]) do
            M.options[k] = v
        end
    end
end

function M.save_config()
    local all_config = read_all_config()
    all_config[MyName] = M.options

    local file = io.open(config_path, "w")
    if file then
        file:write(json.encode(all_config, { indent = true }))
        file:close()
        print(string.format("\ay[HSBots] Saved UI config to %s\ax", config_path))
    else
        print(string.format("\ar[HSBots] Failed to write UI config to %s\ax", config_path))
    end
end

function M.update()
    local now = elapsed()
    local targetInterval = get_target_refresh_interval()
    if now - lastRefreshTime >= targetInterval then
        refreshPeers()
        lastRefreshTime = now
    end
    publishHealthStatus()
end

mq.bind("/savepeerui", function()
    M.save_config()
end)

mq.bind("/peerui", function(line)
    local args = type(line) == "string" and line:match("^%s*(.-)%s*$") or ""
    local cmd, rest = args:match("^(%S+)%s*(.-)$")
    cmd = cmd and cmd:lower() or ""

    if cmd == "importprofile" or cmd == "importsort" then
        local ok, message = import_profile_from_character(rest)
        set_sort_import_status(message, not ok)
        print(string.format("%s[HSBots] %s\ax", ok and "\ag" or "\ar", message))
        return
    end

    if cmd == "help" or cmd == "" then
        print("\ay[HSBots] Commands:\ax")
        print("  /peerui importprofile <character>")
        print("  /peerui importsort <character>  (alias)")
        print("  /peerui help")
        return
    end

    print(string.format("\ar[HSBots] Unknown /peerui command: %s\ax", cmd))
    print("  /peerui importprofile <character>")
end)

function M.init()
    print("[HSBots] Initializing...")
    MyName = utils.safeTLO(mq.TLO.Me.CleanName, "Unknown")
    MyServer = utils.safeTLO(mq.TLO.EverQuest.Server, "Unknown")
    if MyName == "Unknown" or MyServer == "Unknown" then
        print('\ar[HSBots] Failed to get character name or server.\ax')
        return
    end

    M.load_config()
    actor_mailbox = actors.register('peer_status', peer_message_handler)
    if not actor_mailbox then
        print('\ar[HSBots] Failed to register actor mailbox "peer_status".\ax')
        return
    end
    print("[HSBots] Actor mailbox registered successfully.")

    if isEZLinuxServer() then
        mq.event("aa_display_capture", "Unspent AA: #1#", aaDisplayCallback)
        mq.event("aa_gain_capture", "#*#You now have #1# ability point(s)#*#", aaGainCallback)
        requestAAUpdate()
    end

    refreshPeers()
    print("[HSBots] Initialization complete.")
end

function M.get_peer_data()
    return {
        list          = M.peer_list,
        count         = #M.peer_list,
        my_aa         = getActualAAPoints(),
        cached_height = cachedPeerHeight,
    }
end

function M.get_refresh_interval()
    return get_target_refresh_interval() or REFRESH_INTERVAL_MS
end

function M.get_saved_character_names()
    return get_saved_character_names()
end

function M.import_profile_from_character(source_name)
    local ok, message = import_profile_from_character(source_name)
    set_sort_import_status(message, not ok)
    print(string.format("%s[HSBots] %s\ax", ok and "\ag" or "\ar", message))
    return ok, message
end

function M.import_sort_from_character(source_name)
    return M.import_profile_from_character(source_name)
end

M.formatNumberWithCommas = formatNumberWithCommas

return M
