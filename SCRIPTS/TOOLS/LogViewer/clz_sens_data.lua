---- #########################################################################
---- #                                                                       #
---- # License: Creative Commons Attribution-NoDerivatives 4.0 (CC BY-ND)    #
---- # https://creativecommons.org/licenses/by-nd/4.0/                       #
---- #                                                                       #
---- # You are free to use and modify this software for personal use.        #
---- # You may share this software in its original, unmodified form,         #
---- # as long as appropriate credit is given to the original author.        #
---- #                                                                       #
---- # Redistribution of modified versions is NOT permitted.                 #
---- #                                                                       #
---- # Copyright (c) 2023-2026 Offer Shmuely. All rights reserved.           #
---- #                                                                       #
---- #########################################################################

local args = {...}
local APP_DIR = args[1]
local m_log = args[2]
local app_name = args[3]
local m_utils = args[4]
local m_tables = args[5]
local m_lib_file_parser = args[6]


-- local table_explorer = assert(loadScript("/WIDGETS/_libs/table_explorer.lua"))()

local M = {
    kind = "clz_sens_data",
    m_log = m_log,
    app_name = app_name,
    m_tables = m_tables,
    m_utils = m_utils,
    m_lib_file_parser = m_lib_file_parser,

    colId = nil, -- column id in the log file
    idx = -1,

    min = 9999,
    max = -9999,
    minpos = 0,
    maxpos = 0,
    sensorName = "---",
    name = "---",
    unit = "---",
    conversionProgress = 0,

    raw_values = {},
    -- points = {},
    line_points = {},

    -- for graph use
    xStep = 1,
    graphConfigSens = nil,
    yScale = 100,
    DEFAULT_CENTER_Y = 120,
    empty_line_y = -1,
    cursor_y = -1,
    visible = true,
}

--function cache
local math_floor = math.floor
local math_fmod = math.fmod
local math_abs = math.abs
local string_gmatch = string.gmatch
local string_gsub = string.gsub
local string_len = string.len
local string_sub = string.sub
local string_char = string.char
local string_byte = string.byte

local function log(fmt, ...)
    M.m_log.info(string.format("[%s-%d]", M.kind, M.idx) .. fmt, ...)
end

function M.init(sensIdx, colId, columnName)
    log("init(idx: %s, colId: %s, columnName: %s)", sensIdx, colId, columnName)

    M.colId = -1
    M.idx = -1

    M.min = 9999
    M.max = -9999
    M.minpos = 0
    M.maxpos = 0
    M.sensorName = "---"
    M.name = "---"
    M.unit = "---"
    M.precision = 0
    M.conversionProgress = -1

    M.raw_values = {}
    M.line_points = {}

    if colId == -1 then
        return
    end

    M.idx = sensIdx
    M.colId = colId
    log("columnName: %s", columnName)
    local i = string.find(columnName, "%(")
    if (i ~= nil) then
        M.sensorName = string.sub(columnName, 0, i - 1)
        M.unit = string.sub(columnName, i + 1, #columnName - 1)
    else
        M.sensorName = columnName
        M.unit = ""
    end

    -- choose precision based on sensor name
    if     M.sensorName == "RxBat"
        or M.sensorName == "TxBat"
        or M.sensorName == "Batt"
        or M.sensorName == "Vcel"
        or M.sensorName == "Vbec"
        or M.sensorName == "Vbat"
        or M.sensorName == "Cell"
        or M.sensorName == "cel1"
        or M.sensorName == "cel2"
        or M.sensorName == "cel3"
        or M.sensorName == "bat1"
        or M.sensorName == "bat2"
        or M.sensorName == "bat3"
        then
        M.precision = 2
    end

    M.conversionProgress = 1
    M.empty_line_y = M.DEFAULT_CENTER_Y + 5*sensIdx
    log("init(%s, colId: %s, %s, unit: %s, precision: %s)", M.idx, M.colId, M.sensorName, M.unit, M.precision)

end

function M.setConfig(cfg)
    M.graphConfigSens = cfg
end

function M.valsCount()
    return #(M.raw_values)
end

function M.isUsed()
    return (M.colId > -1)
end
function M.isNotUsed()
    return (M.colId == -1)
end

function M.isUsedAndReady()
    return M.isUsed() and (M.min ~= 0 or M.max ~= 0)
end

function M.clearLinePoints()
    M.line_points = {}
end

function M.addValFromLine(lineVals)
    if M.colId == -1 then
        return
    end
    -- log("addValFromLine(idx:%s, colId: %s)", M.idx, M.colId)

    local idx = #M.raw_values + 1

    -- missing/non-numeric cell: repeat previous value instead of aborting the whole load
    M.raw_values[idx] = tonumber(lineVals[M.colId]) or M.raw_values[idx - 1] or 0

    -- table_explorer.print(M.raw_values, string.format("M.raw_values (%d)", idx))
end

function M.calcMinMax()
    if M.colId == -1 then
        return
    end

    local cnt = 0
    for i = M.conversionProgress, #M.raw_values, 1 do
        -- assert(M.raw_values[i], "fillMorePoints: values[i] is nil")
        local val = M.raw_values[i]

        M.conversionProgress = M.conversionProgress + 1
        cnt = cnt + 1

        if i == 1 then
            -- seed from the first sample; the 9999/-9999 defaults break for values beyond that range
            M.min = val
            M.minpos = i
            M.max = val
            M.maxpos = i
        end

        if val < M.min then
            M.min = val
            M.minpos = i
        end
        if val > M.max then
            M.max = val
            M.maxpos = i
        end

        if cnt > 100 then
            -- temporary return to avoid long loop, will continue in the next call
            return false
        end
    end
    return true
end

------------------------------------------------------------------------------------------------

function M.calc_graph_line(graphConfig)
    if M.isUsedAndReady() == false then
        return
    end

    local yScale = (M.max - M.min) / graphConfig.lines_area_offset.h

    -- only render the currently windowed slice (1-based, relative), keeping the line under the
    -- native lvgl line widget's real (much smaller than LVGL's int16 coord range) rendering limit
    local start_i = math.max(1, graphConfig.window_start)
    local end_i = math.min(#M.raw_values, graphConfig.window_start + graphConfig.window_span - 1)

    M.line_points = {}
    local local_idx = 0
    for i = start_i, end_i do
        local_idx = local_idx + 1
        local x1 = graphConfig.valPos2x(i)
        local y = graphConfig.lines_area_offset.y + graphConfig.lines_area_offset.h - ((M.raw_values[i] - M.min) / yScale)
        if M.min == M.max then
            y = M.empty_line_y
        end

        y = math.min(math.max(y, graphConfig.lines_area_offset.y), graphConfig.lines_area_offset.y + graphConfig.lines_area_offset.h)
        M.line_points[local_idx] = {x1, y}
    end
end

function M.build_ui_line(box)
    if M.isUsed() == false then
        return
    end

    box:line({
        pts=function() return M.line_points end,
        color=function() return M.graphConfigSens.color end,
        thickness=2,
        visible=function() return M.isUsed() and M.visible==true end
    })
end

return M

