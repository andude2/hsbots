-- commons/commands.lua
-- Actor-based peer command and foreground switching system for HSBots (Hailstone)
local mq = require('mq')
local imgui = require('ImGui')
local actors = require('actors')

local M = {}

M.show_help_window = { value = false }

local COMMAND_HELP = {
    { cmd = "/aca <cmd>",              desc = "Run <cmd> on all other connected peers" },
    { cmd = "/acaa <cmd>",             desc = "Run <cmd> on all connected peers including yourself" },
    { cmd = "/acg <cmd>",              desc = "Run <cmd> on other connected peers in your group" },
    { cmd = "/acga <cmd>",             desc = "Run <cmd> on connected peers in your group including yourself" },
    { cmd = "/acz <cmd>",              desc = "Run <cmd> on other connected peers in your current zone" },
    { cmd = "/acza <cmd>",             desc = "Run <cmd> on connected peers in your current zone including yourself" },
    { cmd = "/acgz <cmd>",             desc = "Run <cmd> on other connected peers in your group and current zone" },
    { cmd = "/acgza <cmd>",            desc = "Run <cmd> on connected peers in your group and current zone including yourself" },
    { cmd = "/act <peer> <cmd>",       desc = "Run <cmd> on one peer (short alias for /actell)" },
    { cmd = "/actell <peer> <cmd>",    desc = "Run <cmd> on one peer" },
    { cmd = "/actexec <cmd>",          desc = "Run <cmd> locally" },
    { cmd = "/aclist",                 desc = "List currently connected peers" },
    { cmd = "/acalias <alias> <cmd>",  desc = "Run <cmd> on peers in an alias group (peer_aliases.lua)" },
    { cmd = "/acreloadaliases",        desc = "Reload alias groups from peer_aliases.lua" },
    { cmd = "/acdebug",                desc = "Dump loaded alias groups to chat" },
    { cmd = "/achelp",                 desc = "Toggle this /ac command help window" },
}

local alias_file_path = mq.configDir .. '/peer_aliases.lua'
local aliases = {}

local MAILBOX_NAME = 'peer_command'
local actor = nil
local connectedPeers = {}
local last_peer_refresh = 0
local announced_name = nil
local PEER_REFRESH_INTERVAL_MS = 60000
local PEER_TIMEOUT_MS = 300000

local function tablelength(tbl)
    local count = 0
    for _ in pairs(tbl) do count = count + 1 end
    return count
end

local function peer_name()
    return mq.TLO.Me.CleanName()
end

local function peer_server()
    return mq.TLO.EverQuest.Server()
end

local function check_remove_peer(peer)
    return function(status)
        if status and status < 0 then
            print("[HSBots] Lost connection to peer: " .. tostring(peer))
            connectedPeers[peer] = nil
        end
    end
end

local function announce_presence()
    if not actor then return end
    local me = peer_name()
    if not me or me == '' then return end
    actor:send({ mailbox = MAILBOX_NAME }, { type = 'Announce', from = me })
    announced_name = me
end

local function handle_message(message)
    local data = message()
    if not data or type(data) ~= 'table' then
        return
    end

    local me = peer_name()
    if data.type == 'Announce' then
        if data.from and data.from ~= me then
            connectedPeers[data.from] = mq.gettime()
            message:send({ type = 'Register', from = me })
        end
    elseif data.type == 'Register' then
        if data.from and data.from ~= me then
            connectedPeers[data.from] = mq.gettime()
        end
    elseif data.type == 'Foreground' then
        if not data.target or data.target == me then
            mq.cmd('/foreground')
        end
    elseif data.type == 'Command' then
        local cmd = data.command
        local intended = data.target
        if cmd and cmd ~= '' and (not intended or intended == me) then
            print(string.format('\ag[HSBots] Executing: \ay%s\ax', cmd))
            mq.cmd(cmd)
        end
    end
end

function M.debug_aliases()
    print("\ay[HSBots] DEBUG: Dumping raw aliases table\ax")
    for k, v in pairs(aliases) do
        if type(v) == "table" then
            print(string.format("  Key: '%s' Members: %s", k, table.concat(v, ", ")))
        else
            print(string.format("  Key: '%s' Value: %s", k, tostring(v)))
        end
    end
end

function M.define_alias(name, members)
    if type(name) == "string" and type(members) == "table" then
        local key = name:lower()
        aliases[key] = members
        print(string.format("[HSBots] Alias '%s' defined with %d members", key, #members))
    else
        print("\ar[HSBots] Invalid alias definition\ax")
    end
end

local function write_default_alias_file()
    local defaults = {
        healers = { "ClericOne", "ClericTwo" },
        tanks = { "WarriorMain", "PaladinAlt" },
        casters = {},
    }
    local ok, err = pcall(mq.pickle, alias_file_path, defaults)
    if not ok then
        print(string.format("\ar[HSBots] Failed to create alias file at %s: %s\ax", alias_file_path, tostring(err)))
        return
    end
    print(string.format("\ay[HSBots] Wrote default alias file to: %s\ax", alias_file_path))
end

function M.load_aliases()
    aliases = {}
    local chunk = loadfile(alias_file_path)
    if not chunk then
        write_default_alias_file()
        chunk = loadfile(alias_file_path)
        if not chunk then
            return
        end
    end

    local ok, parsed = pcall(chunk)
    if not ok or type(parsed) ~= 'table' then
        print(string.format("\ar[HSBots] Failed to load aliases from: %s\ax", alias_file_path))
        return
    end

    for key, val in pairs(parsed) do
        if type(key) == 'string' and type(val) == 'table' then
            local members = {}
            for _, name in ipairs(val) do
                if type(name) == 'string' then
                    local trimmed = name:match("^%s*(.-)%s*$")
                    if trimmed and trimmed ~= "" then
                        table.insert(members, trimmed)
                    end
                end
            end
            if #members > 0 then
                aliases[key:lower()] = members
            end
        end
    end

    print(string.format("[HSBots] Loaded %d aliases", tablelength(aliases)))
end

function M.get_alias(name)
    if not name then return nil end
    local lowered = name:lower()
    local result = aliases[lowered]
    if not result then
        for k, v in pairs(aliases) do
            if k:lower() == lowered then
                return v
            end
        end
    end
    return result
end

function M.reload()
    M.load_aliases()
end

function M.list_aliases()
    print("\ag[HSBots] Alias groups:\ax")
    for k, v in pairs(aliases) do
        print(string.format("  %s: %s", k, table.concat(v, ", ")))
    end
end

function M.foreground(peer, server)
    if not peer or peer == '' or not actor then return false end
    local header = { mailbox = MAILBOX_NAME, character = peer }
    local srv = server or peer_server()
    if srv and srv ~= '' then
        header.server = srv
    end
    actor:send(header, { type = 'Foreground', target = peer })
    return true
end

function M.send(peer_or_list, command)
    if not peer_or_list or not command or not actor then return 0 end

    local function send_to_peer(peer)
        local target_name = nil
        if connectedPeers[peer] then
            target_name = peer
        else
            for connectedPeer in pairs(connectedPeers) do
                if connectedPeer:lower() == peer:lower() then
                    target_name = connectedPeer
                    break
                end
            end
        end

        if not target_name then
            return false
        end

        local header = { mailbox = MAILBOX_NAME, character = target_name }
        local srv = peer_server()
        if srv and srv ~= '' then
            header.server = srv
        end
        actor:send(header, { type = 'Command', command = command, target = target_name }, check_remove_peer(target_name))
        return true
    end

    if type(peer_or_list) == "table" then
        local sent = 0
        for _, peer in ipairs(peer_or_list) do
            if send_to_peer(peer) then sent = sent + 1 end
        end
        if sent > 0 then
            print(string.format('[HSBots] Command sent to %d peers: %s', sent, command))
        end
        return sent
    end

    local sent = send_to_peer(peer_or_list) and 1 or 0
    if sent == 1 then
        print(string.format('[HSBots] Command sent to %s: %s', peer_or_list, command))
    end
    return sent
end

function M.broadcast(command)
    if not command or not actor then return 0 end

    local sent = 0
    local me = peer_name()
    local srv = peer_server()
    for peer in pairs(connectedPeers) do
        if peer ~= me then
            local header = { mailbox = MAILBOX_NAME, character = peer }
            if srv and srv ~= '' then
                header.server = srv
            end
            actor:send(header, { type = 'Command', command = command, target = peer }, check_remove_peer(peer))
            sent = sent + 1
        end
    end

    if sent > 0 then
        print(string.format('[HSBots] Command sent to %d peers: %s', sent, command))
    else
        print('\ay[HSBots] No peers connected to receive command\ax')
    end
    return sent
end

function M.maintain()
    local now = mq.gettime()

    for peer, last_seen in pairs(connectedPeers) do
        if now - last_seen > PEER_TIMEOUT_MS then
            print(string.format('\ay[HSBots] Peer %s connection timed out\ax', peer))
            connectedPeers[peer] = nil
        end
    end

    local me = peer_name()
    if (me and me ~= '' and me ~= announced_name) or (now - last_peer_refresh >= PEER_REFRESH_INTERVAL_MS) then
        announce_presence()
        last_peer_refresh = now
    end
end

function M.list_peers()
    local count = 0
    print('\ag[HSBots] Connected peers:\ax')
    for peer in pairs(connectedPeers) do
        print(string.format('  - %s', peer))
        count = count + 1
    end
    if count == 0 then
        print('  No peers connected')
    end
    return count
end

local function is_in_my_group(name)
    local ok, members = pcall(function() return mq.TLO.Group.Members() end)
    if not ok or not members or members <= 0 then
        return false
    end
    local ok_m, present = pcall(function()
        local m = mq.TLO.Group.Member(name)
        return m ~= nil and m() ~= nil
    end)
    return ok_m and present == true
end

local function is_in_my_zone(name)
    local ok, present = pcall(function()
        local s = mq.TLO.Spawn(string.format('pc "%s"', name))
        return s ~= nil and s() ~= nil
    end)
    return ok and present == true
end

local function send_filtered(cmd, predicate, include_self, usage)
    if cmd == '' then
        print("Usage: " .. usage)
        return
    end

    local me = peer_name()
    local targets = {}
    for peer in pairs(connectedPeers) do
        if peer ~= me and predicate(peer) then
            table.insert(targets, peer)
        end
    end

    if #targets > 0 then
        M.send(targets, cmd)
    elseif not include_self then
        print('\ay[HSBots] No matching peers connected.\ax')
    end

    if include_self then
        mq.cmd(cmd)
    end
end

-- Bind commands
mq.bind("/actexec", function(...)
    local cmd = table.concat({ ... }, " ")
    if cmd == '' then
        print("Usage: /actexec <command>")
        return
    end
    print(string.format('[HSBots] Executing locally: %s', cmd))
    mq.cmd(cmd)
end)

mq.bind("/acaa", function(...)
    local cmd = table.concat({ ... }, " ")
    if cmd == '' then
        print("Usage: /acaa <command>")
        return
    end
    M.broadcast(cmd)
    mq.cmdf("%s", cmd)
end)

mq.bind("/aca", function(...)
    local cmd = table.concat({ ... }, " ")
    if cmd == '' then
        print("Usage: /aca <command>")
        return
    end
    M.broadcast(cmd)
end)

mq.bind("/acg", function(...)
    send_filtered(table.concat({ ... }, " "), is_in_my_group, false, "/acg <command>")
end)

mq.bind("/acga", function(...)
    send_filtered(table.concat({ ... }, " "), is_in_my_group, true, "/acga <command>")
end)

mq.bind("/acz", function(...)
    send_filtered(table.concat({ ... }, " "), is_in_my_zone, false, "/acz <command>")
end)

mq.bind("/acza", function(...)
    send_filtered(table.concat({ ... }, " "), is_in_my_zone, true, "/acza <command>")
end)

mq.bind("/acgz", function(...)
    send_filtered(table.concat({ ... }, " "), function(peer)
        return is_in_my_group(peer) and is_in_my_zone(peer)
    end, false, "/acgz <command>")
end)

mq.bind("/acgza", function(...)
    send_filtered(table.concat({ ... }, " "), function(peer)
        return is_in_my_group(peer) and is_in_my_zone(peer)
    end, true, "/acgza <command>")
end)

local function handle_tell(...)
    local args = { ... }
    if #args < 2 then
        print("Usage: /act <peer> <command> (or /actell <peer> <command>)")
        return
    end
    local peer = args[1]
    local cmd = table.concat(args, " ", 2)
    if M.send(peer, cmd) == 0 then
        print(string.format('\ar[HSBots] Failed to send command to %s\ax', peer))
    end
end

mq.bind("/act", handle_tell)
mq.bind("/actell", handle_tell)

mq.bind("/aclist", function()
    M.list_peers()
end)

mq.bind("/acalias", function(...)
    local args = { ... }
    if #args < 2 then
        print("Usage: /acalias <alias> <command>")
        M.list_aliases()
        return
    end

    local alias = args[1]:lower()
    local cmd = table.concat(args, " ", 2)
    local members = M.get_alias(alias)
    if not members then
        print(string.format("\ar[HSBots] Alias '%s' not found.\ax", alias))
        M.list_aliases()
        return
    end

    local connected = {}
    for _, peer in ipairs(members) do
        if connectedPeers[peer] then
            table.insert(connected, peer)
        else
            for connectedPeer in pairs(connectedPeers) do
                if connectedPeer:lower() == peer:lower() then
                    table.insert(connected, connectedPeer)
                    break
                end
            end
        end
    end

    if #connected == 0 then
        print(string.format("\ar[HSBots] No connected peers in alias '%s'.\ax", alias))
        return
    end

    local sent = M.send(connected, cmd)
    print(string.format("[HSBots] Sent to %d connected members of alias '%s': %s", sent, alias, cmd))
end)

mq.bind("/acreloadaliases", function()
    M.reload()
    print("\ag[HSBots] Aliases reloaded from INI.\ax")
end)

mq.bind("/acdebug", function()
    M.debug_aliases()
end)

mq.bind("/achelp", function()
    M.show_help_window.value = not M.show_help_window.value
end)

function M.draw_help_window()
    if not M.show_help_window.value then return end

    imgui.SetNextWindowSize(ImVec2(560, 420), ImGuiCond.FirstUseEver)
    local open, visible = imgui.Begin("HSBots Command Help (/achelp)", M.show_help_window.value, ImGuiWindowFlags.NoCollapse)
    M.show_help_window.value = open

    if visible then
        imgui.TextColored(ImVec4(0.7, 0.9, 1, 1), "HSBots /ac Commands")
        imgui.SameLine()
        imgui.TextDisabled("(single / command syntax)")
        imgui.Separator()

        local tableFlags = bit32.bor(
            ImGuiTableFlags.Borders,
            ImGuiTableFlags.RowBg,
            ImGuiTableFlags.Resizable,
            ImGuiTableFlags.ScrollY
        )
        if imgui.BeginTable("##ACHelpTable", 2, tableFlags) then
            imgui.TableSetupColumn("Command", ImGuiTableColumnFlags.WidthFixed, 190)
            imgui.TableSetupColumn("Description", ImGuiTableColumnFlags.WidthStretch)
            imgui.TableHeadersRow()

            for _, entry in ipairs(COMMAND_HELP) do
                imgui.TableNextRow()
                imgui.TableNextColumn()
                imgui.TextColored(ImVec4(1, 1, 0.7, 1), entry.cmd)
                imgui.TableNextColumn()
                imgui.TextWrapped(entry.desc)
            end
            imgui.EndTable()
        end
    end

    imgui.End()
end

function M.init()
    if actor then return end

    actor = actors.register(MAILBOX_NAME, handle_message)
    if not actor then
        print('\ar[HSBots] Failed to register actor mailbox: ' .. MAILBOX_NAME .. '\ax')
        return
    end
    print('[HSBots] Registered actor mailbox: ' .. MAILBOX_NAME)

    announce_presence()
    last_peer_refresh = mq.gettime()
    M.load_aliases()
end

M.init()

return M
