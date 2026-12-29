-- commons/utils.lua
-- Shared utility functions for HSBots

local utils = {}

-- Safely access TLO members, returning a default value if nil
function utils.safeTLO(fn, default)
    local status, result = pcall(fn)
    if status and result ~= nil then
        return result
    end
    return default
end

-- Simple set helper (replaces MQ's mq.set module)
function utils.makeSet(values)
    local items = {}
    for _, v in ipairs(values) do
        items[v] = true
    end
    return {
        contains = function(_, key)
            return key ~= nil and items[key] == true
        end,
    }
end

-- Format numbers with suffixes (k, m, b)
function utils.cleanNumber(num, precision, percAlways)
    if num == nil then return "0" end
    precision = precision or 0
    percAlways = percAlways or false
    local label

    if num >= 1000000000 then
        label = string.format("%." .. precision .. "f b", num / 1000000000)
    elseif num >= 1000000 then
        label = string.format("%." .. precision .. "f m", num / 1000000)
    elseif num >= 1000 then
        label = string.format("%." .. precision .. "f k", num / 1000)
    elseif not percAlways then
        label = string.format("%.0f", num)
    else
        label = string.format("%." .. precision .. "f", num)
    end
    return label
end

-- Deep copy utility
function utils.deepcopy(orig)
    if type(orig) ~= 'table' then
        return orig
    end
    local copy = {}
    for orig_key, orig_value in next, orig, nil do
        copy[utils.deepcopy(orig_key)] = utils.deepcopy(orig_value)
    end
    local mt = getmetatable(orig)
    if mt then
        setmetatable(copy, utils.deepcopy(mt))
    end
    return copy
end

return utils
