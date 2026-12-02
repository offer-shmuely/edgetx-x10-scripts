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
---- # Copyright (c) 2023-2026 Offer Shmuely. All rights reserved.          #
---- #                                                                       #
---- #########################################################################

local args = {...}
local APP_DIR = args[1]
local m_log = args[2]
local app_name = args[3]
local m_utils = args[4]
local m_tables = args[5]
local m_lib_file_parser = args[6]
local app_ver = args[7]

-- local table_explorer=assert(loadScript("/WIDGETS/_libs/table_explorer.lua"))()

-- better font size names
local FS={FONT_38=XXLSIZE,FONT_24=XLSIZE, FONT_16=DBLSIZE,FONT_12=MIDSIZE,FONT_8=0,FONT_6=SMLSIZE}
local lvSCALE = lvgl.LCD_SCALE or 1
local is800 = (LCD_W==800)

local MAX_SENSORS = 4

local M = {
    kind="clz_graph",
    m_log = m_log,
    app_name = app_name,
    m_tables = m_tables,
    m_utils = m_utils,
    m_lib_file_parser = m_lib_file_parser,
    app_ver = app_ver,
}

local bGraph
local graphTimeBase = 0
local sens_data = {}
local filename = "---"
local show_dbg = false
local show_settings = false
local is_recalc_state = false
local is_min_max_on_window = false

local timeline_marks = {}

local zoom_list_txt  = {"1x", "2x", "4x", "6x", "8x", "10x", "20x", "30x"}
local zoom_list_scale = { 10 ,  20 ,  40 ,  60 ,  80 ,  100 ,  200 ,  300}
local DEFAULT_ZOOM_IDX = 2

local header_h = 35*lvSCALE
local TIMELINE_H = 28*lvSCALE

local graphConfig = {
    x_scrool = 0,
    center_pos = {x=0, y=0},
    xStep = 1,
    window_start = 1, -- absolute valPos rendered at local x=0 (windowed rendering, see calc_graph_params)
    window_span = 1,  -- number of valPos units covered by the rendered window
    zoom_level_idx = DEFAULT_ZOOM_IDX,
    zoom_level_txt = zoom_list_txt[DEFAULT_ZOOM_IDX],
    zoom_level_scale = zoom_list_scale[DEFAULT_ZOOM_IDX],
    reset_to_time = nil,
    needReLayout = false,
    graph_area = {
        x = 0,
        y = header_h,
        w = LCD_W,
        h = LCD_H - header_h,
    },
    lines_area_offset = { -- relative to graph_area
        x = 0, -- update later
        y = 20*lvSCALE,
        w = -1, -- update later
        h = -1, -- update later
    },
}
graphConfig.lines_area_offset.w=graphConfig.graph_area.w
graphConfig.lines_area_offset.h=graphConfig.graph_area.h - graphConfig.lines_area_offset.y - TIMELINE_H - 0*lvSCALE

local cursor_data = {
    cursor_x = LCD_W / 2,
    cursor_time_sec = 0,
    cursor_pos_idx = 2, -- 1: left, 2: center, 3: right
    vals = {
        {x1 = 0, y1 = 0, v_txt = "---", txt_w = 0, rank = 0},
        {x1 = 0, y1 = 0, v_txt = "---", txt_w = 0, rank = 1},
        {x1 = 0, y1 = 0, v_txt = "---", txt_w = 0, rank = 2},
        {x1 = 0, y1 = 0, v_txt = "---", txt_w = 0, rank = 3},
    },
    visible = true,
    -- is_dragging = false,
    labels_box = {
        dx = 40*lvSCALE, -- x + 40*lvSCALE,
        y = graphConfig.graph_area.y + 95*lvSCALE,
        w = 130*lvSCALE,
        h = 105*lvSCALE,
    }

}


graphConfig.valPos2x = function(valPos)
    return (valPos - graphConfig.window_start) * graphConfig.xStep
end

graphConfig.x2valPos = function(x)
    return math.floor(x / graphConfig.xStep) + graphConfig.window_start
end

local graphConfigSens = {
    { color = GREEN, valx =  20, valy = 249, minx = 5, miny = 220, maxx = 5, maxy = 30 },
    { color = RED,   valx = 130, valy = 249, minx = 5, miny = 205, maxx = 5, maxy = 45 },
    { color = WHITE, valx = 250, valy = 249, minx = 5, miny = 190, maxx = 5, maxy = 60 },
    { color = BLUE,  valx = 370, valy = 249, minx = 5, miny = 175, maxx = 5, maxy = 75 }
}

local function log(fmt, ...)
    M.m_log.info(string.format("[%s]", M.kind)..fmt, ...)
end

function M.init(graphTimeBase1, sens1, sens2, sens3, sens4, filename1)
    log("init(graphTimeBase1: %s)", graphTimeBase1)
    graphTimeBase = graphTimeBase1
    filename = filename1
    sens_data = { sens1, sens2, sens3, sens4 }
    for sensIdx = 1, MAX_SENSORS, 1 do
        sens_data[sensIdx].setConfig(graphConfigSens[sensIdx])
    end

    -- clear full-resolution points so calc_ graph_ line re-samples to 101 screen points
    for sensIdx = 1, MAX_SENSORS, 1 do
        sens_data[sensIdx].clearLinePoints()
    end
    graphConfig.zoom_level_scale = zoom_list_scale[DEFAULT_ZOOM_IDX] -- reset zoom level
end

local function doubleDigits(value)
    if value < 10 then
        return "0" .. value
    else
        return value
    end
end

local function toDuration1(totalSeconds)
    local hours = math.floor(totalSeconds / 3600)
    totalSeconds = totalSeconds - (hours * 3600)
    local minutes = math.floor(totalSeconds / 60)
    local seconds = math.floor(totalSeconds - (minutes * 60))
    return doubleDigits(hours) .. ":" .. doubleDigits(minutes) .. ":" .. doubleDigits(seconds);
end

local function toDuration_tenths(totalSeconds)
    local tenths = math.floor(totalSeconds % 1 * 10)
    return toDuration1(totalSeconds) .. "." .. tenths
end

local function formatNumerCompressed(sensor, value)
    if value == nil then return "--" end

    -- if sensor.sensorName == "RxBat" then return string.format("%.2f", value) end
    -- if sensor.sensorName == "TxBat" then return string.format("%.2f", value) end
    if sensor.precision == 1 then return string.format("%.1f", value) end
    if sensor.precision == 2 then return string.format("%.2f", value) end
    if sensor.precision == 3 then return string.format("%.3f", value) end

    if value > 0 and value < 10 then
        return string.format("%.1f", value)
    else
        return string.format("%d", value)
    end
end

-- find total data length (use longest active sensor)
local function get_data_count()
    local data_count = 0
    for i = 1, MAX_SENSORS do
        if sens_data[i].isUsed() then
            data_count = math.max(data_count, sens_data[i].valsCount())
        end
    end
    return data_count
end

-- the underlying lvgl line widget silently stops drawing points past some native pixel-width
-- limit well below LVGL's ~int16 coord range (measured ~8000px on a real long log - see chat) -
-- so a single line can never span the whole file; render only a window of samples near the
-- current scroll position instead, and shift that window as the user scrolls (rebase_window_if_needed)
local MAX_LINE_PX = 8000

-- recenter the rendering window (valPos units) on an absolute valPos, clamped to the data bounds
local function set_window(center_valpos, data_count)
    local half = math.floor(graphConfig.window_span / 2)
    local start_v = math.floor(center_valpos - half)
    local max_start = math.max(1, data_count - graphConfig.window_span + 1)
    if start_v < 1 then start_v = 1 end
    if start_v > max_start then start_v = max_start end
    graphConfig.window_start = start_v
end

local function calc_graph_params()
    local minStep = 0.3
    local maxStep = 10

    -- absolute valPos that must stay visible once xStep/window below are recomputed (uses the OLD scale/window)
    local center_valpos = graphConfig.reset_to_time
        and (graphConfig.reset_to_time * graphTimeBase)
        or graphConfig.x2valPos(graphConfig.x_scrool + cursor_data.cursor_x)

    -- interpolate by tier index (not raw zoom_level_scale) so xStep always spans exactly
    -- [minStep, maxStep] across all tiers, whatever zoom_list_scale's numbers are (fixes
    -- 20x/30x overshooting maxStep, since their scale values 200/300 don't fit the old /99 formula)
    graphConfig.xStep = minStep + (graphConfig.zoom_level_idx - 1) * (maxStep - minStep) / (#zoom_list_txt - 1)

    local data_count = get_data_count()
    graphConfig.window_span = math.max(1, math.floor(MAX_LINE_PX / graphConfig.xStep))
    set_window(center_valpos, data_count)
end

local function calc_graph_cursor()
    ---- draw cursor
    local cursorX = graphConfig.x_scrool + cursor_data.cursor_x
    local cursorValPos = graphConfig.x2valPos(cursorX)
    local cursorFrac = (cursorX - graphConfig.valPos2x(cursorValPos)) / graphConfig.xStep

    if graphConfig.reset_to_time == nil then
        cursor_data.cursor_time_sec = math.floor(cursorValPos / graphTimeBase * 10) / 10
    end
    -- log("calc_graph_cursor cursor_time_sec: %s, cursorValPos: %s, cursorFrac: %.2f", cursor_data.cursor_time_sec, cursorValPos, cursorFrac)

    -- draw cursor values
    for sensIdx = 1, MAX_SENSORS, 1 do
        if sens_data[sensIdx].isUsedAndReady() == false then
            goto continue -- poor man continue
        end

        -- line_points is windowed (1-based, relative to graphConfig.window_start); translate the absolute valPos
        local local_idx = cursorValPos - graphConfig.window_start + 1
        if sens_data[sensIdx].line_points[local_idx] == nil then
            goto continue -- poor man continue
        end

        -- estimate the y between two points (linear interpolation)
        local y0 = sens_data[sensIdx].line_points[local_idx][2]
        local pt1 = sens_data[sensIdx].line_points[local_idx + 1]
        local c_y = pt1 and (y0 + cursorFrac * (pt1[2] - y0)) or y0

        -- estimate the value between two points (linear interpolation)
        local v0 = sens_data[sensIdx].raw_values[cursorValPos]
        local v1 = sens_data[sensIdx].raw_values[cursorValPos + 1]
        local c_val = v1 and (v0 + cursorFrac * (v1 - v0)) or v0
        -- local c_val = sens_data[sensIdx].raw_values[cursorValPos]

        -- cursor values
        sens_data[sensIdx].cursor_y = c_y
        cursor_data.vals[sensIdx].x1 = cursor_data.cursor_x + 30
        cursor_data.vals[sensIdx].y1 = 120 + 25 * sensIdx
        cursor_data.vals[sensIdx].v_txt = sens_data[sensIdx].sensorName .. ": " .. formatNumerCompressed(sens_data[sensIdx], c_val) .. sens_data[sensIdx].unit
        cursor_data.vals[sensIdx].txt_w, cursor_data.vals[sensIdx].txt_h = lcd.sizeText(cursor_data.vals[sensIdx].v_txt)
        cursor_data.vals[sensIdx].txt_w = math.max(cursor_data.vals[sensIdx].txt_w, 40)

        :: continue ::
    end

    -- sort sensor labels vertically by value: higher value (smaller cursor_y) ? smaller rank ? higher on screen
    local active_sens = {}
    for i = 1, MAX_SENSORS do
        if sens_data[i].isUsedAndReady() then
            active_sens[#active_sens + 1] = i
        end
    end
    table.sort(active_sens, function(a, b)
        return (sens_data[a].cursor_y or 9999) < (sens_data[b].cursor_y or 9999)
    end)
    for rank_0 = 1, #active_sens do
        cursor_data.vals[active_sens[rank_0]].rank = rank_0 - 1
    end
    for i = 1, MAX_SENSORS do
        if not sens_data[i].isUsedAndReady() then
            cursor_data.vals[i].rank = i - 1
        end
    end

    -- table_explorer.print(cursor_data, "cursor_data")
end

local function calc_timeline(graphConfig)
    log("draw_timeline() timeline_marks count: %d", #timeline_marks)
    local px_per_sec = graphConfig.xStep * graphTimeBase
    -- adaptive tick: start at 10s, widen x3 until pixel spacing is readable
    local MIN_TICK_PX = 12 * lvSCALE
    local tick_sec = 10
    if px_per_sec > 0 then
        while tick_sec * px_per_sec < MIN_TICK_PX do
            tick_sec = tick_sec * 3
        end
    end
    local data_count = get_data_count()
    timeline_marks = {}
    if px_per_sec <= 0 or graphTimeBase <= 0 or data_count <= 0 then return end
    local total_sec = data_count / graphTimeBase
    local MIN_LABEL_PX = 40 * lvSCALE
    local label_on_minor = (tick_sec * px_per_sec >= MIN_LABEL_PX)

    -- only build ticks covering the currently rendered window; x is window-relative via valPos2x
    -- (must match the line's own window - absolute tick positions across the whole file would hit
    -- the same native pixel-width ceiling the line does, at high zoom on a long file)
    local win_end_valpos = math.min(data_count, graphConfig.window_start + graphConfig.window_span - 1)
    local win_start_sec = (graphConfig.window_start - 1) / graphTimeBase
    local win_end_sec = math.min(total_sec, win_end_valpos / graphTimeBase)

    local t = math.max(0, math.floor(win_start_sec / tick_sec) - 1) * tick_sec
    while t <= win_end_sec + tick_sec do
        local tick_idx = math.floor(t / tick_sec + 0.5)
        timeline_marks[#timeline_marks + 1] = {
            x          = math.floor(graphConfig.valPos2x(t * graphTimeBase + 1)),
            t          = math.floor(t + 0.5),
            is_major   = (tick_idx % 3 == 0),
            show_label = (tick_idx % 3 == 0) or label_on_minor,
        }
        t = t + tick_sec
    end
end

local function calc_window_minmax(sensIdx)
    local start_pos = math.max(1, graphConfig.x2valPos(graphConfig.x_scrool))
    local end_pos = graphConfig.x2valPos(graphConfig.x_scrool + LCD_W)
    local rv = sens_data[sensIdx].raw_values
    local w_min, w_max = math.huge, -math.huge
    for i = start_pos, end_pos do
        local v = rv[i]
        if v then
            if v > w_max then w_max = v end
            if v < w_min then w_min = v end
        end
    end
    if w_min == math.huge then w_min = 0 end
    if w_max == -math.huge then w_max = 0 end
    return w_min, w_max
end

-- shift the rendering window when the live scroll position nears its edge, so more data can be
-- reached without ever laying out a line wider than MAX_LINE_PX. x is adjusted by the same amount
-- the window shifts, so the visible content doesn't jump.
local function rebase_window_if_needed(x)
    local data_count = get_data_count()
    local content_px = graphConfig.window_span * graphConfig.xStep
    -- margin is a fixed pixel distance from either true edge that triggers a rebase
    local margin = LCD_W * 2
    -- shift by half the window on every rebase - this MUST land well clear of both margins
    -- (shift_px >> margin), or a right-edge shift lands inside the left-edge trigger zone and
    -- immediately shifts back, ping-ponging every tick since scrollTo runs every frame regardless
    -- of whether the user is actively scrolling
    local shift_valpos = math.max(1, math.floor(graphConfig.window_span * 0.5))

    if x < margin and graphConfig.window_start > 1 then
        local new_start = math.max(1, graphConfig.window_start - shift_valpos)
        local delta = graphConfig.window_start - new_start
        if delta > 0 then
            graphConfig.window_start = new_start
            x = x + delta * graphConfig.xStep
            for sensIdx = 1, MAX_SENSORS, 1 do
                sens_data[sensIdx].calc_graph_line(graphConfig)
            end
            calc_timeline(graphConfig)
        end
    elseif (content_px - x - LCD_W) < margin and (graphConfig.window_start + graphConfig.window_span - 1) < data_count then
        local max_start = math.max(1, data_count - graphConfig.window_span + 1)
        local new_start = math.min(max_start, graphConfig.window_start + shift_valpos)
        local delta = new_start - graphConfig.window_start
        if delta > 0 then
            graphConfig.window_start = new_start
            x = x - delta * graphConfig.xStep
            for sensIdx = 1, MAX_SENSORS, 1 do
                sens_data[sensIdx].calc_graph_line(graphConfig)
            end
            calc_timeline(graphConfig)
        end
    end

    return x
end

local function recalculateGraph()
    local t1 = getTime()*10

    calc_graph_params()

    for sensIdx = 1, MAX_SENSORS, 1 do
        -- local t0 = getTime()*10
        sens_data[sensIdx].calc_graph_line(graphConfig) -- include clearLinePoints
        -- log("recalculateGraph()/calc_graph_line(%d) done in %d ms",sensIdx, (getTime()*10 - t0))
    end

    calc_graph_cursor()

    -- local t0 = getTime()*10
    calc_timeline(graphConfig)
    -- log("recalculateGraph()/calc_timeline() done in %d ms", (getTime()*10 - t0))

    graphConfig.needReLayout = false
    is_recalc_state = false
    log("recalculateGraph() done in %d ms", (getTime()*10 - t1))
end


function M.state_SHOW_GRAPH_INIT()

    recalculateGraph()

    lvgl.clear()

    -- background
    lvgl.rectangle({x=0, y=0, w=LCD_W, h=LCD_H, color=BLACK, filled=true})

    -- header
    lvgl.rectangle({x= 0, y=0, w=LCD_W, h=header_h, color=GREY, filled=true,
        children={
            -- filename
            {type="label", x=5*lvSCALE, y=10*lvSCALE, text=function() return string.format("%s", filename or "---") end, color=WHITE, font=FS.FONT_6},

            -- settings button
            {type="button", x=LCD_W-80*lvSCALE, w=75*lvSCALE, y=2, h=33*lvSCALE, text="Settings", --color=BLACK,
                press=function()
                    show_settings = not show_settings
                    log("settings button pressed, show_settings: %s",show_settings)
                    return (show_settings==true) and 1 or 0
                end
            },

            -- zoom button
            {type="button", x=LCD_W-160*lvSCALE, w=50*lvSCALE, y=2, h=33*lvSCALE, text=" + + + ",
                press=function()
                    log("zoom button + pressed")
                    graphConfig.zoom_level_idx = graphConfig.zoom_level_idx + 1
                    graphConfig.zoom_level_idx = math.min(graphConfig.zoom_level_idx, #zoom_list_txt)
                    graphConfig.zoom_level_txt = zoom_list_txt[graphConfig.zoom_level_idx]
                    log("Selected zoom-level: %s", graphConfig.zoom_level_txt)
                    graphConfig.reset_to_time = cursor_data.cursor_time_sec
                    graphConfig.zoom_level_scale = zoom_list_scale[graphConfig.zoom_level_idx]
                    graphConfig.needReLayout = true
                end
            },
            {type="button", x=LCD_W-220*lvSCALE, w=50*lvSCALE, y=2, h=33*lvSCALE, text=" - - - ",
                press=function()
                    log("zoom button - pressed")
                    graphConfig.zoom_level_idx = graphConfig.zoom_level_idx - 1
                    graphConfig.zoom_level_idx = math.max(graphConfig.zoom_level_idx, 1)
                    graphConfig.zoom_level_txt = zoom_list_txt[graphConfig.zoom_level_idx]
                    log("Selected zoom-level: %s", graphConfig.zoom_level_txt)
                    graphConfig.reset_to_time = cursor_data.cursor_time_sec
                    graphConfig.zoom_level_scale = zoom_list_scale[graphConfig.zoom_level_idx]
                    graphConfig.needReLayout = true
                end
            },
            {type="button", x=LCD_W-310*lvSCALE, w=80*lvSCALE, y=2, h=33*lvSCALE, text="cursor off",
                press=function()
                    log("cursor button pressed")
                    cursor_data.visible = false
                    cursor_data.cursor_x = LCD_W /2 -- reset to center so the zoom will be around the center
                    log("cursor_data.visible: %s", cursor_data.visible)
                end
            },

        }
    })


    bGraph = nil -- drop the stale box from a previous build; scrollTo runs during lvgl.box() creation
    bGraph = lvgl.box({x=graphConfig.graph_area.x, y=graphConfig.graph_area.y, w=graphConfig.graph_area.w, h=graphConfig.graph_area.h,
        scrollDir=lvgl.SCROLL_HOR,
        scrolled = function(x, y)
            -- scrolling occurs
            -- log("Scrolled: x,y=%sx%s", x,y)
            graphConfig.x_scrool = x -- keep cursor/window-minmax reads live during drag (scrollTo only commits once per tick)
            calc_graph_cursor()
        end,
        scrollTo = function()
            -- if cursor_data.is_dragging then
            --     return cursor_data.last_non_scroll_x, cursor_data.last_non_scroll_y
            -- end
            if not bGraph then return graphConfig.x_scrool, 0 end
            local x, y = bGraph:getScrollPos()
            graphConfig.center_pos.x = x
            graphConfig.center_pos.y = y
            -- cursor_data.last_non_scroll_x = x
            -- cursor_data.last_non_scroll_y = y

            -- Only apply reset_to_time once recalculation is done (needReLayout = false).
            -- scrollTo fires after every state_SHOW_GRAPH return (same firmware tick).
            -- If a zoom just happened, needReLayout is still true here because
            -- recalculateGraph() hasn't run yet ? xStep is still OLD.
            -- Applying the scroll now would compute a wrong target x.
            -- We wait until the next tick when recalculateGraph() has updated xStep.
            if graphConfig.reset_to_time and not graphConfig.needReLayout then
                local t = graphConfig.reset_to_time
                graphConfig.reset_to_time = nil -- reset after use
                -- scroll so that the cursor time stays under the cursor bar.
                -- add half a step to land in the middle of the target sample,
                -- avoiding float floor rounding to the previous sample.
                x = graphConfig.valPos2x(t * graphTimeBase) + graphConfig.xStep * 0.5 - cursor_data.cursor_x
                if x < 0 then x = 0 end
                log("scrollTo: reset_to_time: %s, cursor_x: %s, new_x: %s", t, cursor_data.cursor_x, x)
            end

            if not graphConfig.needReLayout then
                x = rebase_window_if_needed(x)
            end

            graphConfig.x_scrool = x
            return x, y
        end
    })

    -- lvgl.rectangle({x=graphConfig.graph_area.x, y=graphConfig.graph_area.y, w=graphConfig.graph_area.w, h=graphConfig.graph_area.h, color=YELLOW, filled=false})
    -- bGraph:rectangle({x=graphConfig.lines_area_offset.x, y=graphConfig.lines_area_offset.y, w=graphConfig.lines_area_offset.w, h=graphConfig.lines_area_offset.h, color=GREEN, filled=false})

    -- timeline ticks & labels

    -- timeline
    local TIMELINE_Y = graphConfig.graph_area.y + graphConfig.graph_area.h - TIMELINE_H +5*lvSCALE

    calc_timeline(graphConfig)
    local timeline_slot_count = #timeline_marks
    -- lvgl.rectangle({x=0, y=TIMELINE_Y, w=LCD_W, h=TIMELINE_H, color=BLACK, filled=true, opacity=130})
    lvgl.rectangle({x=0, y=TIMELINE_Y, w=LCD_W, h=1*lvSCALE, color=GREY, filled=true})
    for s = 1, timeline_slot_count do
        local slot = s
        bGraph:vline({
            pos=function()
                local m = timeline_marks[slot]
                if not m then return -9999, TIMELINE_Y - 35*lvSCALE end
                -- local tick_y = m.is_major and (gArea_h - TIMELINE_H + 2*lvSCALE) or (gArea_h - TIMELINE_H + 5*lvSCALE)
                local tick_y = TIMELINE_Y - 35*lvSCALE
                return m.x, tick_y
            end,
            size=function()
                local m = timeline_marks[slot]
                if not m then return 1*lvSCALE, 8*lvSCALE end
                local tick_h = m.is_major and 10*lvSCALE or 4*lvSCALE
                return 1*lvSCALE, tick_h
            end,
            color=LIGHTGREY,
        })
        bGraph:label({
            pos=function()
                local m = timeline_marks[slot]
                if not m or not m.show_label then
                    return -9999, TIMELINE_Y - 32*lvSCALE
                end
                return m.x - 15*lvSCALE, TIMELINE_Y - 34*lvSCALE
            end,
            text=function()
                local m = timeline_marks[slot]
                if not m or not m.show_label then return "" end
                local str = toDuration1(m.t)
                if m.t < 3600 then str = string.sub(str, 4) end
                return str
            end,
            visible=function()
                local m = timeline_marks[slot]
                return m ~= nil and m.show_label == true
            end,
            color=LIGHTGREY,
            font=FS.FONT_6,
        })
    end

    -- lines
    for sensIdx = 1, MAX_SENSORS, 1 do
        sens_data[sensIdx].build_ui_line(bGraph)
    end

    -- cursor labels box
    lvgl.rectangle({
        pos=function() return cursor_data.cursor_x + cursor_data.labels_box.dx, cursor_data.labels_box.y end,
        w=cursor_data.labels_box.w, h=cursor_data.labels_box.h,
        filled=true, rounded=8 ,color=LIGHTGREY, opacity=150,
        visible=function() return cursor_data.visible end
    })

    -- zoom level
    lvgl.label({color=WHITE, font=FS.FONT_8,
        x=LCD_W-80*lvSCALE, y=graphConfig.graph_area.y,
        text=function()
            return string.format("Zoom: %s", graphConfig.zoom_level_txt)
        end,
    })



    -- cursor line
    local y_c_line = 20*lvSCALE
    lvgl.vline({w=1*lvSCALE, h=graphConfig.graph_area.h-y_c_line-20*lvSCALE, dashGap=5, dashWidth=5, color=WHITE,
        pos=function() return cursor_data.cursor_x, graphConfig.graph_area.y+y_c_line end,
        visible=function() return cursor_data.visible end
    })

    -- cursor time
    lvgl.label({color=WHITE, font=FS.FONT_8,
        pos=function() return cursor_data.cursor_x-17*lvSCALE, graphConfig.graph_area.y end,
        text=function()
            local str_time = toDuration_tenths(cursor_data.cursor_time_sec)
            if cursor_data.cursor_time_sec < 3600 then
                str_time = string.sub(str_time, 4)
            end
            return str_time or "--"
        end,
        visible=function() return cursor_data.visible end
    })

    -- cursor values
    for sensIdx = 1, MAX_SENSORS, 1 do
        -- local valLabel_x = 30 + (sensIdx-1)*150*lvSCALE
        -- local valLabel_y = 2
        -- local valLabel_x = (sensIdx==1 or sensIdx==3) and LCD_W/2-100*lvSCALE-cursor_data.vals[sensIdx].txt_w or LCD_W/2+100*lvSCALE
        -- local valLabel_y = (sensIdx<=2) and 3*lvSCALE or gArea_h-30*lvSCALE

        local valLabel_x = cursor_data.cursor_x + 50*lvSCALE
        local valLabel_y_base = graphConfig.graph_area.y + 100*lvSCALE

        if sens_data[sensIdx].isUsed() then
            lvgl.rectangle({
                pos=function()
                    return cursor_data.cursor_x + 50*lvSCALE, valLabel_y_base + cursor_data.vals[sensIdx].rank * 25*lvSCALE
                end,
                size=function() return cursor_data.vals[sensIdx].txt_w + 4*lvSCALE, 19*lvSCALE end,
                color=graphConfigSens[sensIdx].color,
                filled=true,
                rounded=3,
                visible=function() return sens_data[sensIdx].visible and cursor_data.visible end
            })

            lvgl.label({
                pos=function()
                    return cursor_data.cursor_x + 50*lvSCALE + 2, valLabel_y_base + cursor_data.vals[sensIdx].rank * 25*lvSCALE
                end,
                color=BLACK, font=FS.FONT_8,
                text=function() return cursor_data.vals[sensIdx].v_txt or "--" end,
                visible=function() return sens_data[sensIdx].visible and cursor_data.visible end
            })

            lvgl.line({
                pts=function() return {
                    -- vline side
                    {cursor_data.cursor_x, graphConfig.graph_area.y + (sens_data[sensIdx].cursor_y or 0)},
                    -- label side
                    {cursor_data.cursor_x + 50*lvSCALE, valLabel_y_base + cursor_data.vals[sensIdx].rank * 25*lvSCALE + 12*lvSCALE}
                }
                end,
                color=function() return graphConfigSens[sensIdx].color end,
                thickness=1,
                visible=function() return sens_data[sensIdx].visible and cursor_data.visible end
            })

            lvgl.circle({
                pos=function()
                    return cursor_data.cursor_x, graphConfig.graph_area.y + (sens_data[sensIdx].cursor_y or 0) -- vline side
                end,
                radius=4*lvSCALE,
                color=graphConfigSens[sensIdx].color,
                filled=true,
                visible=function() return sens_data[sensIdx].visible and cursor_data.visible end
            })

        end
    end

    -- settings
    local settings_dx = 5*lvSCALE
    local settings_h = LCD_H - header_h
    local settings_w = 150*lvSCALE
    local h = 60*lvSCALE
    local bSettings=lvgl.box({x=LCD_W-settings_w+0, y=header_h, w=settings_w, h=settings_h, visible=function() return show_settings end})


    -- settings min/max on window
    bSettings:box({x=0, y=4*lvSCALE, w=settings_w, h=200*lvSCALE,visible=function() return show_settings end,
        children={
            {type="rectangle", x=0, y=0, w=settings_w-2*settings_dx, h=40*lvSCALE, color=WHITE, filled=true, rounded=5, opacity=240},
            {type="label",     x=5*lvSCALE, y=2*lvSCALE, text="window\nmin/max", color=BLACK, font=FS.FONT_6},
            {type="toggle", x=settings_w-65*lvSCALE, y=4*lvSCALE,
                get = function()
                    return (is_min_max_on_window==true and 1 or 0)
                end,
                set = function(i)
                    is_min_max_on_window = (i==1) and true or false
                end ,
            },
        }
    })


    -- settings per sensor
    for sensIdx = 1, MAX_SENSORS, 1 do
        local y_pos = 50*lvSCALE + (sensIdx-1)*(h+5*lvSCALE)

        bSettings:box({x=0, y=y_pos, w=settings_w, h=200*lvSCALE,visible=function() return show_settings end,
            children={
                {type="rectangle", x=0, y=0, w=settings_w-2*settings_dx, h=h, color=graphConfigSens[sensIdx].color, filled=true, rounded=5, opacity=240},
                -- {type="label", x=5*lvSCALE, y=2*lvSCALE, text=function() return string.format("[%s] %d-%d %s", sens_data[sensIdx].sensorName, sens_data[sensIdx].min, sens_data[sensIdx].max, sens_data[sensIdx].unit) end, color=BLACK, font=FS.FONT_8},

                -- sensor name
                {type="label", x=5*lvSCALE, y=2*lvSCALE, text=function() return (sens_data[sensIdx].unit~="") and string.format("%s [%s]", sens_data[sensIdx].sensorName, sens_data[sensIdx].unit) or string.format("%s", sens_data[sensIdx].sensorName)end, color=BLACK, font=FS.FONT_8},

                   -- min
                {type="label", x=5*lvSCALE, y=36*lvSCALE, color=BLACK, font=FS.FONT_6,
                        text=function()
                            if is_min_max_on_window then
                                local w_min = calc_window_minmax(sensIdx)
                                return string.format("Min: %s %s", formatNumerCompressed(sens_data[sensIdx], w_min), sens_data[sensIdx].unit)
                            end
                            return string.format("Min: %s %s", formatNumerCompressed(sens_data[sensIdx], sens_data[sensIdx].min), sens_data[sensIdx].unit)
                        end
                   },

                   -- max
                {type="label", x=5*lvSCALE, y=20*lvSCALE, color=BLACK, font=FS.FONT_6,
                        text=function()
                            if is_min_max_on_window then
                                local _, w_max = calc_window_minmax(sensIdx)
                                return string.format("Max: %s %s", formatNumerCompressed(sens_data[sensIdx], w_max), sens_data[sensIdx].unit)
                            end
                            return string.format("Max: %s %s", formatNumerCompressed(sens_data[sensIdx], sens_data[sensIdx].max), sens_data[sensIdx].unit)
                        end
                   },


                -- {type="button", x=20*lvSCALE, y=25*lvSCALE, h=25*lvSCALE, text="-", color=BLACK,
                --     press=function()
                --         log("sens_data[sensIdx].max: %s", sens_data[sensIdx].max)
                --         sens_data[sensIdx].max = sens_data[sensIdx].max - 1
                --         graphConfig.needReLayout = true
                --     end
                -- },
                -- {type="button", x=40*lvSCALE, y=25*lvSCALE, h=25*lvSCALE, text="+", color=BLACK,
                --     press=function()
                --         log("sens_data[sensIdx].max: %s", sens_data[sensIdx].max)
                --         sens_data[sensIdx].max = sens_data[sensIdx].max + 1
                --         graphConfig.needReLayout = true
                --     end
                -- },
                {type="toggle", x=settings_w-65*lvSCALE, y=2*lvSCALE,
                    get = function()
                        return (sens_data[sensIdx].visible==true and 1 or 0)
                    end,
                    set = function(i)
                        sens_data[sensIdx].visible = (i==1) and true or false
                    end ,
                },
            }
        })
    end

    lvgl.rectangle({x=LCD_W-100*lvSCALE, y=LCD_H-16*lvSCALE, w=100*lvSCALE, h=16*lvSCALE, filled=true, color=BLACK})
    lvgl.image({x=LCD_W-100*lvSCALE, y=LCD_H-16*lvSCALE, w=100*lvSCALE, h=16*lvSCALE, file=APP_DIR.."/img/bg4.png"})
    lvgl.label({x=5*lvSCALE, y=TIMELINE_Y-16*lvSCALE, text="v" .. app_ver, color=GREY, font=FS.FONT_6})


    -- debug info
    lvgl.box({x=10, y=150, visible=function() return show_dbg end,
        children={
            -- {type="label", x=0, y=0,  text=function() return string.format("graph: start: %d, graphSize: %d", graphStart, graphSize) end, font=FS.FONT_6, color=LIGHTGREY},
            {type="label", x=0, y=30*lvSCALE, text=function() return string.format("graph: xStep: %.2f", sens_data[1].xStep) end, font=FS.FONT_6, color=LIGHTGREY},
            {type="label", x=0, y=45*lvSCALE, text=function() return string.format("load: %s%%", getUsage()) end, font=FS.FONT_6, color=LIGHTGREY},
            {type="label", x=0, y=60*lvSCALE, text=function() return string.format("cursor: x=%s, time=%s", cursor_data.cursor_pos_idx, cursor_data.cursor_time_sec) end, font=FS.FONT_6, color=LIGHTGREY},
            -- {type="label", x=0, y=75*lvSCALE, text=function() return string.format("cursor.visible=%s (tap: %d)",cursor_data.visible, tap_count) end, font=FS.FONT_6, color=LIGHTGREY},
        }
    })

    lvgl.rectangle({
        pos=function() return LCD_W/2 - 150*lvSCALE, LCD_H/2 - 40*lvSCALE end,
        w=300*lvSCALE, h=80*lvSCALE,
        filled=true, rounded=8, color=BLACK, opacity=220,
        visible=function() return is_recalc_state end
    })
    lvgl.label({
        pos=function() return LCD_W/2 - 100*lvSCALE, LCD_H/2 - 20*lvSCALE end,
        color=WHITE, font=FS.FONT_16,
        text=function() return string.format("Zoom: %s ...", graphConfig.zoom_level_txt) end,
        visible=function() return is_recalc_state end
    })

    return 0
end

local last_tap_time = -999  -- getTime() of last processed tap (units = 10 ms)
local stick_ail_target_time = nil  -- private accumulator for aileron scroll; never overwritten by calc_graph_cursor
local stick_rud_last_step_t = -999999 -- last rudder zoom step time in ms

function M.state_SHOW_GRAPH(event, touchState)
    -- log("state_SHOW_GRAPH event: %s, touchState.tapCount: %s", event, touchState and touchState.tapCount or "---")

    -- show debug
    local switch_val = getValue('SA')
    show_dbg = switch_val > 1000
    -- show_dbg = false -- disable debug for now



    if event == EVT_TOUCH_TAP then
        cursor_data.visible = true
        local max_cursor_box_width = cursor_data.labels_box.dx + cursor_data.labels_box.w
        local max_cursor_box_pos = LCD_W - max_cursor_box_width
        cursor_data.cursor_x = math.min(touchState.x, max_cursor_box_pos)  -- avoid going out of bounds on the right side (cursor labels box)
        log("tap: x=%d, y=%d, visible=%s", touchState.x, touchState.y, cursor_data.visible)
    end


    -- rudder stick zooms the graph (two speed zones, time-gated discrete steps)
    --   dead zone  : |rud| < 100          -> no action
    --   middle zone: 100 <= |rud| < 700   -> 1 step every 0.5 s
    --   top zone   : |rud| >= 700         -> 2 steps every 0.5 s
    local rud_amount = 0 - getValue('rud')  -- invert: stick UP -> positive -> zoom in
    local RUD_DEAD_ZONE     = 100
    local RUD_TOP_ZONE      = 700   -- above this = top (fast) zone
    local RUD_INTERVAL      = 500   -- 500 ms between steps (same for both zones)
    if math.abs(rud_amount) > RUD_DEAD_ZONE then
        local steps = (math.abs(rud_amount) >= RUD_TOP_ZONE) and 2 or 1
        local now = getTime() * 10  -- convert 10-ms ticks to milliseconds
        if (now - stick_rud_last_step_t) >= RUD_INTERVAL then
            local dir = (rud_amount > 0) and -1 or 1
            graphConfig.zoom_level_idx = math.max(1, math.min(#zoom_list_txt, graphConfig.zoom_level_idx + dir * steps))
            graphConfig.zoom_level_txt = zoom_list_txt[graphConfig.zoom_level_idx]
            graphConfig.zoom_level_scale = zoom_list_scale[graphConfig.zoom_level_idx]
            graphConfig.reset_to_time = cursor_data.cursor_time_sec
            graphConfig.needReLayout = true
            stick_rud_last_step_t = now
            log("rud zoom: idx=%d (%s) steps=%d", graphConfig.zoom_level_idx, graphConfig.zoom_level_txt, steps)
        end
    else
        stick_rud_last_step_t = -999999  -- reset: next stick press fires the first step immediately
    end

    -- aileron stick scrolls the graph (no recalculation, just reposition)
    -- ail_target_time is a private accumulator; calc_graph_cursor resets cursor_time_sec to floor()
    -- each frame which would cancel our delta if we used cursor_time_sec as the base.
    local adjust = getValue('ail')
    if math.abs(adjust) > 100 then
        if stick_ail_target_time == nil then
            stick_ail_target_time = cursor_data.cursor_time_sec  -- anchor to current position on first frame
        end
        local scroll_delta = (adjust / 1024) * 1.20  -- log-seconds per frame; tune if needed
        stick_ail_target_time = stick_ail_target_time + scroll_delta
        graphConfig.reset_to_time = stick_ail_target_time
    else
        stick_ail_target_time = nil  -- release: re-sync to cursor position next time stick is used
    end

    -- local x, y = bGraph:getScrollPos()
    -- log("run_GRAPH_Adjust: scroll: %sx%s", x,y)


    if graphConfig.needReLayout then
        if is_recalc_state then
            -- full rebuild (not just recalculateGraph()) so bGraph's native scrollable width
            -- gets re-measured from the new, wider/narrower line content at the new zoom level
            -- (build_ui_line/box creation only happen here, so a bare recalc leaves the old
            -- scroll extent stuck at whatever zoom level bGraph was last (re)built at)
            M.state_SHOW_GRAPH_INIT()
        else
            is_recalc_state = true
            return
        end
    end

    return 0
end

return M

