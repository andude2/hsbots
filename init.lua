-- init.lua (HSBots)
-- Port of EZBots for Hailstone

local mq = require('mq')
local imgui = require('ImGui')
local utils = require('commons.utils')
local peers = require('peers')
local command = require('commons.commands')

-- Global UI State
local combinedUIOpen        = { value = true }
local combinedUIInitialized = false
local showPeerAAWindow      = peers.show_aa_window
local showSortWindow        = peers.show_sort_editor
local MIN_FONT_SCALE        = 0.5
local MAX_FONT_SCALE        = 2.0
local FONT_SCALE_STEP       = 0.1

local function get_peer_font_scale()
    return math.min(MAX_FONT_SCALE, math.max(MIN_FONT_SCALE, tonumber(peers.options.font_scale) or 1.0))
end

local function DrawPlayerStats()
    local name = utils.safeTLO(mq.TLO.Me.CleanName, "Unknown")
    local level = utils.safeTLO(mq.TLO.Me.Level, 0)
    local pct_hp = utils.safeTLO(mq.TLO.Me.PctHPs, 0)
    local max_mana = utils.safeTLO(mq.TLO.Me.MaxMana, 0)
    local pct_mana = utils.safeTLO(mq.TLO.Me.PctMana, 0)
    local max_endurance = utils.safeTLO(mq.TLO.Me.MaxEndurance, 0)
    local pct_endurance = (max_endurance > 0) and utils.safeTLO(mq.TLO.Me.PctEndurance, 0) or 0

    imgui.TextColored(ImVec4(1, 1, 0.7, 1), string.format("Name: %s (Lvl %d)", name, level))

    local availW = imgui.GetContentRegionAvail()
    if availW and availW > 80 then
        imgui.SameLine(availW - 48)
    else
        imgui.SameLine()
    end
    if imgui.SmallButton("-##fontScaleDown") then
        peers.options.font_scale = math.max(MIN_FONT_SCALE, get_peer_font_scale() - FONT_SCALE_STEP)
    end
    imgui.SameLine()
    if imgui.SmallButton("+##fontScaleUp") then
        peers.options.font_scale = math.min(MAX_FONT_SCALE, get_peer_font_scale() + FONT_SCALE_STEP)
    end
    if imgui.IsItemHovered() then
        imgui.SetTooltip("Adjust Font Scale")
    end

    local hpText = string.format("HP: %.0f%%", pct_hp)
    local manaText = (max_mana > 0) and string.format("Mana: %.0f%%", pct_mana) or "Mana: N/A"
    local endText = (max_endurance > 0) and string.format("End: %.0f%%", pct_endurance) or "End: N/A"

    imgui.Text(hpText)
    imgui.SameLine(75)
    imgui.TextColored(ImVec4(0.6, 0.8, 1, 1), manaText)
    imgui.SameLine(160)
    imgui.TextColored(ImVec4(1, 0.7, 0.5, 1), endText)
end

local function CombinedUI()
    if not combinedUIInitialized then
        imgui.SetNextWindowSize(ImVec2(350, 700), ImGuiCond.FirstUseEver)
        combinedUIInitialized = true
    end

    local windowFlags = peers.options.borderless and ImGuiWindowFlags.NoTitleBar or ImGuiWindowFlags.None
    local open, visible = imgui.Begin("HSBots", combinedUIOpen.value, windowFlags)
    combinedUIOpen.value = open

    if visible then
        if imgui.BeginPopupContextWindow("##HubContext") then
            imgui.Text("Switcher Options")
            imgui.Separator()

            peers.options.show_name          = imgui.Checkbox("Show Name", peers.options.show_name)
            peers.options.show_hp            = imgui.Checkbox("Show HP (%)", peers.options.show_hp)
            peers.options.show_endurance     = imgui.Checkbox("Show End (%)", peers.options.show_endurance)
            peers.options.show_mana          = imgui.Checkbox("Show Mana (%)", peers.options.show_mana)
            peers.options.show_pethp         = imgui.Checkbox("Show PetHP (%)", peers.options.show_pethp)
            peers.options.show_aa            = imgui.Checkbox("Show AA", peers.options.show_aa)
            peers.options.show_tribute       = imgui.Checkbox("Show Tribute", peers.options.show_tribute)
            peers.options.show_tribute_value = imgui.Checkbox("Show Tribute Value", peers.options.show_tribute_value)
            peers.options.show_distance      = imgui.Checkbox("Show Distance", peers.options.show_distance)
            peers.options.show_target        = imgui.Checkbox("Show Target", peers.options.show_target)
            peers.options.show_combat        = imgui.Checkbox("Show Combat", peers.options.show_combat)
            peers.options.show_casting       = imgui.Checkbox("Show Casting", peers.options.show_casting)
            peers.options.show_group         = imgui.Checkbox("Show Group Status", peers.options.show_group)
            peers.options.borderless         = imgui.Checkbox("Borderless", peers.options.borderless)
            peers.options.show_player_stats  = imgui.Checkbox("Show Player Stats", peers.options.show_player_stats)
            peers.options.use_class          = imgui.Checkbox("Use Class Name", peers.options.use_class)
            imgui.Separator()

            if imgui.BeginMenu("Sort By") then
                for _, mode in ipairs({ "Alphabetical", "HP", "Distance", "Class", "Group", "Custom" }) do
                    local label = (mode == "HP") and "HP (Asc)" or (mode == "Distance" and "Distance (Asc)" or mode)
                    if imgui.MenuItem(label, nil, peers.options.sort_mode == mode) then
                        peers.options.sort_mode = mode
                    end
                end
                imgui.EndMenu()
            end

            imgui.Separator()
            if imgui.MenuItem("Show Sort Window") then
                showSortWindow.value = not showSortWindow.value
            end

            if imgui.BeginMenu("Import Saved Peer UI") then
                local savedCharacters = peers.get_saved_character_names()
                if #savedCharacters == 0 then
                    imgui.TextDisabled("No saved characters found")
                else
                    for _, charName in ipairs(savedCharacters) do
                        if imgui.MenuItem(charName) then
                            peers.import_profile_from_character(charName)
                        end
                    end
                end
                imgui.EndMenu()
            end

            imgui.Separator()
            if imgui.MenuItem("Show AA Window", nil, showPeerAAWindow.value) then
                showPeerAAWindow.value = not showPeerAAWindow.value
            end
            if imgui.MenuItem("Show /ac Help", nil, command.show_help_window.value) then
                command.show_help_window.value = not command.show_help_window.value
            end
            if imgui.MenuItem("Save Config Now") then
                peers.save_config()
            end

            imgui.EndPopup()
        end

        if peers.options.show_player_stats then
            DrawPlayerStats()
            imgui.Separator()
            imgui.Spacing()
        end

        local peerData = peers.get_peer_data()
        imgui.TextColored(ImVec4(0.7, 0.9, 1, 1), string.format("Peer Switcher (%d)", peerData.count))
        local availW = imgui.GetContentRegionAvail()
        if availW and availW > 140 then
            imgui.SameLine(availW - 95)
        else
            imgui.SameLine()
        end
        imgui.TextColored(ImVec4(0.8, 0.8, 1, 1), string.format("My AA: %d", peerData.my_aa))
        if imgui.IsItemHovered() then
            imgui.SetTooltip("Click to toggle Peer AA window")
        end
        if imgui.IsItemClicked() then
            showPeerAAWindow.value = not showPeerAAWindow.value
        end
        imgui.Separator()

        local opened = imgui.BeginChild("PeerListChild", ImVec2(0, peerData.cached_height), false, ImGuiWindowFlags.None)
        if opened then
            imgui.SetWindowFontScale(get_peer_font_scale())
            peers.draw_peer_list()
        end
        imgui.EndChild()
    end
    imgui.End()

    peers.draw_aa_window()
    peers.draw_sort_editor()
    command.draw_help_window()

    if not combinedUIOpen.value then
        print("[HSBots] UI closed, exiting script.")
        mq.exit()
    end
end

-- Initialization
print("[HSBots] Initializing...")
local gameState = utils.safeTLO(mq.TLO.MacroQuest.GameState, "UNKNOWN")
if gameState ~= "INGAME" then
    print("\ar[HSBots] Not in game. Please enter the world and restart script.\ax")
    mq.exit()
end

peers.init()
mq.imgui.init('HSBotsUI', CombinedUI)

print("[HSBots] Running.")
while mq.TLO.MacroQuest.GameState() == "INGAME" do
    peers.update()
    command.maintain()
    mq.doevents()
    mq.delay(peers.get_refresh_interval())
end

print("[HSBots] Stopped.")
