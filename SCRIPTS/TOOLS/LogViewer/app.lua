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

-- This script display a log file as a graph
-- Original Author: Herman Kruisman (RealTadango) (original version: https://raw.githubusercontent.com/RealTadango/FrSky/master/OpenTX/LView/LView.lua)
-- Current Author: Offer Shmuely
-- Date: 2023-2026

-- to get help:
-- change in lib_log.lua to "ENABLE_LOG_FILE=true"
-- change in lib_log.lua to "ENABLE_LOG_TO_FILE= false"
-- run the script ...
-- send me the log file that will be created on: /SCRIPTS/TOOLS/LogViewer/app.log

local app_ver = "2.8"

local args = {...}
local APP_DIR = args[1]
local m_log = args[2]
local app_name = args[3]
local m_utils = args[4]
local m_tables = args[5]
local m_lib_file_parser = args[6]
local m_index_file = args[7]

local M = {}


local lvSCALE = lvgl.LCD_SCALE or 1
local is800 = (LCD_W==800)

--function cache
local string_gmatch = string.gmatch
local string_gsub = string.gsub

local heap = 2048
local hFile
local min_log_sec_to_show = 60

local log_file_list_raw = {}
local log_file_list_raw_idx = -1

local log_file_list_fullinfo = {}
local log_file_list_friendly_names = {}
local filter_model_name
local filter_model_name_idx = 1
local model_name_list = { "-- all --" }
local date_list = { "-- all --" }
local bddLogFile2 = nil

local INDEX_TYPE = {ALL=1, LAST_10=2, TODAY=3, LAST_ONE=4}
local index_type = INDEX_TYPE.TODAY

local filename
local filename_idx = 1
local accuracy_idx = 1
local file_data_info = {
    is_new = nil,
    start_time = nil,
    end_time = nil,
    total_seconds = nil,
    total_lines = nil,
    start_index = nil,
    col_with_data_str = nil,
    all_col_str = nil
}


local columns_by_header = {}
local columns_with_data = {}
local current_session = nil
local FIRST_VALID_COL = 2

-- state machine
local STATE = {
    SPLASH_INIT = 0,
    SPLASH = 1,
    SELECT_INDEX_TYPE_INIT = 2,
    SELECT_INDEX_TYPE = 3,
    INDEX_FILES_INIT = 4,
    INDEX_FILES = 5,
    SELECT_FILE_INIT = 6,
    SELECT_FILE = 7,

    SELECT_SENSORS_INIT = 8,
    SELECT_SENSORS = 9,

    READ_FILE_DATA_INIT = 10,
    READ_FILE_DATA = 11,
    PARSE_DATA = 12,

    SHOW_GRAPH_INIT = 13,
    SHOW_GRAPH = 14,

    NO_LOGS_INIT = 15,
    NO_LOGS = 16,
}

local state = STATE.SPLASH_INIT
local SPLASH_INTERVAL = 2000

--Graph data
local conversionSensorId = 0
local conversionSensorProgress = 0
local _clz_sens_data = {nil,nil,nil,nil}
local _clz_graph

--File reading data
local valPos = 0
local skipLines = 0
local lines = 0
local index = 0
local buffer = ""

local current_option = 1

local sensorsComboProp = {
    { y =  80, label = "Field 1", values = {}, idx = 1, colId = 0, min = 0 },
    { y = 105, label = "Field 2", values = {}, idx = 1, colId = 0, min = 0 },
    { y = 130, label = "Field 3", values = {}, idx = 1, colId = 0, min = 0 },
    { y = 155, label = "Field 4", values = {}, idx = 1, colId = 0, min = 0 }
}

local select_file_gui_init = false

-- better font size names
local FS={FONT_38=XXLSIZE,FONT_24=XLSIZE, FONT_16=DBLSIZE,FONT_12=MIDSIZE,FONT_8=0,FONT_6=SMLSIZE}

--------------------------------------------------------------
local function log(fmt, ...)
    m_log.info(fmt, ...)
end
--------------------------------------------------------------


-- ---------------------------------------------------------------------------------------------------------

local function compare_dates_inc(a, b)
    return a < b
end
local function compare_dates_dec(a, b)
    return a > b
end

local function compare_names(a, b)
    return a < b
end

local function parse_file_name(file_name)
    local FILE_NAME_PATTERN_1 = "^(.*)-(%d+)-(%d+)-(%d+)-(%d%d)(%d%d)(%d%d).csv$"
    local FILE_NAME_PATTERN_DAY = "^(.*)-(%d+)-(%d+)-(%d+).csv$"

    local modelName, year, month, day, hour, min, sec = string.match(file_name, FILE_NAME_PATTERN_1)
    if modelName == nil then
        -- try all-day logs
        modelName, year, month, day = string.match(file_name, FILE_NAME_PATTERN_DAY)
        hour = 0
        min = 0
        sec = 0
    end
    return modelName, year, month, day, hour, min, sec
end

local function get_log_files_last_fly_date()
    -- find latest log and latest day
    local last_day = "1970-01-01"
    local on_disk_date_list = {}
    local last_log_day_time = "1970-01-01-00-00-00"
    for fn in dir("/LOGS") do
        local modelName, year, month, day, hour, min, sec = parse_file_name(fn)
        if year~=nil and month~=nil and day~=nil then
            local log_day = string.format("%s-%s-%s", year, month, day)
            local log_day_time = string.format("%s-%s-%s-%s-%s-%s", year, month, day, hour, min, sec)
            --log("log_day: %s", log_day)
            if log_day > last_day then
                last_day = log_day
                --log("last_day: %s", last_day)
            end
            if log_day_time > last_log_day_time then
                last_log_day_time = log_day_time
                --log("last_log: %s", last_log)
            end

            m_tables.list_ordered_insert(on_disk_date_list, log_day, compare_dates_inc, 2)
            --m_tables.print(on_disk_date_list, "on_disk_date_list")
        end
    end

    log("latest day: %s, last_log_day_time: %s", last_day, last_log_day_time)
    -- m_tables.print(on_disk_date_list, "on_disk_date_list")
    -- assert(loadScript("/WIDGETS/_libs/table_explorer.lua"))().print(on_disk_date_list, "on_disk_date_list")
    return last_day, last_log_day_time
end

local function get_log_files_list()
    local last_day, last_log_day_time = get_log_files_last_fly_date()
    local log_files_list_all = {}
    local log_files_list_last_10 = {}
    local log_files_list_today = {}
    local log_files_list_latest = {}

    local log_files_sortable = {}
    for fn in dir("/LOGS") do
        --log("fn: %s", fn)

        local modelName, year, month, day, hour, min, sec = parse_file_name(fn)
        if modelName == nil then
            goto next_file
        end
        local log_day = string.format("%s-%s-%s", year, month, day)
        local log_day_time = string.format("%s-%s-%s-%s-%s-%s", year, month, day, hour, min, sec)

        log_files_list_all[#log_files_list_all+1] = fn

        if log_day==last_day then
            log_files_list_today[#log_files_list_today+1] = fn
        end

        log_files_sortable[#log_files_sortable+1] = {
            file_name = fn,
            sort_key = string.format("%04d%02d%02d%02d%02d%02d", tonumber(year), tonumber(month), tonumber(day), tonumber(hour), tonumber(min), tonumber(sec))
        }

        if log_day_time==last_log_day_time then
            log_files_list_latest[#log_files_list_latest+1] = fn
        end
        ::next_file::
    end

    -- dir() order is not chronological
    table.sort(log_files_sortable, function(a, b) return a.sort_key > b.sort_key end)
    for i = 1, math.min(10, #log_files_sortable) do
        log_files_list_last_10[i] = log_files_sortable[i].file_name
    end
    -- m_tables.print(log_files_list_all, "log_files_list_all")
    -- m_tables.print(log_files_list_today, "log_files_list_today")
    -- m_tables.print(log_files_list_latest, "log_files_list_latest")

    if index_type == INDEX_TYPE.ALL then
        log("using files for index of type ALL")
        return log_files_list_all
    elseif index_type == INDEX_TYPE.LAST_10 then
        log("using files for index of type LAST_10")
        return log_files_list_last_10
    elseif index_type == INDEX_TYPE.TODAY then
        log("using files for index of type TODAY")
        return log_files_list_today
    elseif index_type == INDEX_TYPE.LAST_ONE then
        log("using files for index of type LAST_ONE")
        return log_files_list_latest
    end

    log("internal error, unknown index_type: %s", index_type)
    return {}
end

local function onLogFileChange(i)
    if i == nil or log_file_list_fullinfo[i] == nil then
        log("onLogFileChange: invalid file index: %s", i)
        filename_idx = 1
        return
    end

    filename_idx = i
    log("Selected file index: %d", i)
    filename = log_file_list_fullinfo[i].file_name
    log("Selected file index: %d, filename: %s", i, filename)

    if i==1 then
        log("onLogFileChange: selected the first entry, which is the '---' entry, ignoring.")
        return
    end

    --Reset file load data
    log("Reset file load data")
    buffer = ""
    lines = 0
    heap = 2048 * 12

    local is_new, start_time, end_time, total_seconds, total_lines, start_index, col_with_data_str, all_col_str = m_index_file.getFileDataInfo(filename)
    file_data_info = {
        is_new = is_new,
        start_time = start_time,
        end_time = end_time,
        total_seconds = total_seconds,
        total_lines = total_lines,
        start_index = start_index,
        col_with_data_str = col_with_data_str,
        all_col_str = all_col_str
    }

    current_session = {
        startTime = start_time,
        endTime = end_time,
        total_seconds = total_seconds,
        total_lines = total_lines,
        startIndex = start_index,
        col_with_data_str = col_with_data_str,
        all_col_str = all_col_str
    }

    -- update columns
    local columns_temp, cnt = m_utils.split_pipe(col_with_data_str)
    log("state_SELECT_FILE_refresh: #col: %d", cnt)
    m_tables.table_clear(columns_with_data)
    columns_with_data[1] = "---"
    for ic = 1, #columns_temp, 1 do
        local col = columns_temp[ic]
        if m_utils.trim_safe(col) ~= "" then
            columns_with_data[#columns_with_data + 1] = col
            log("state_SELECT_FILE_refresh: col: [%s]", col)
        end
    end

    --log("state_SELECT_FILE_refresh: #columns_with_data: %d", #columns_with_data)
    --for i = #columns_temp, 4, 1 do
    --    columns_with_data[#columns_with_data + 1] = "---"
    --    log("state_SELECT_FILE_refresh: add empty field: %d", i)
    --end
    --m_tables.print(columns_with_data, "state_SELECT_FILE_refresh columns_with_data")

    local columns_temp, cnt = m_utils.split_pipe(all_col_str)
    log("state_SELECT_FILE_refresh: #col: %d", cnt)
    m_tables.table_clear(columns_by_header)
    for ic = 1, #columns_temp, 1 do
        local col = columns_temp[ic]
        columns_by_header[#columns_by_header + 1] = col
        -- log("state_SELECT_FILE_refresh: col: %s", col)
    end

end

local function onAccuracyChange(i)
    local accuracy = i
    log("Selected accuracy: (%d)", i)

    if accuracy == 4 then
        skipLines = 10
        heap = 2048 * 16
    elseif accuracy == 3 then
        skipLines = 5
        heap = 2048 * 16
    elseif accuracy == 2 then
        skipLines = 2
        heap = 2048 * 8
    else
        skipLines = 1
        heap = 2048 * 4
    end
end

local function create_log_file_list()
    m_tables.table_clear(log_file_list_fullinfo)
    m_tables.table_clear(log_file_list_friendly_names)

    local log_files_index_info = m_index_file.getFileListDec()

    table.insert(log_file_list_fullinfo, {
        total_seconds = 0,
        col_with_data_str = "",
        total_lines = 1,
        end_time = "00:00:00",
        start_time = "00:00:00",
        file_name = "---",
        all_col_str = "",
        start_index = 0,
    })
    table.insert(log_file_list_friendly_names, "---")

    for i = 1, #log_files_index_info do
        local log_file_info = log_files_index_info[i]
        local modelName, year, month, day, hour, min, sec = parse_file_name(log_file_info.file_name)

        local is_duration_ok = (log_file_info.total_seconds >= min_log_sec_to_show)
        local is_have_data_ok = (log_file_info.col_with_data_str ~= nil) and (log_file_info.col_with_data_str ~= "")

        if is_duration_ok and is_have_data_ok then
            log_file_info.freindly_name = string.format("%s (%.0fmin)", log_file_info.file_name, log_file_info.total_seconds/60)
            table.insert(log_file_list_fullinfo, log_file_info)
            table.insert(log_file_list_friendly_names, log_file_info.freindly_name)
            log("create_log_file_list: [%s] - OK (filters:%s) (is_duration_ok:%s) (have_data_ok:%s)", log_file_info.file_name, filter_model_name, is_duration_ok, is_have_data_ok)
        else
            log("create_log_file_list: [%s] - FILTERED-OUT (filters:%s) (is_duration_ok:%s) (have_data_ok:%s)", log_file_info.file_name, filter_model_name, is_duration_ok, is_have_data_ok)
        end
    end

    if #log_file_list_friendly_names == 0 then
        table.insert(log_file_list_friendly_names, "not found")
    end

    -- m_tables.print2(log_files_index_info, "getFileListDec")
    -- assert(loadScript("/WIDGETS/_libs/table_explorer.lua"))().print(log_files_index_info, "getFileListDec")
    -- m_tables.print(log_file_list_friendly_names, "log_file_list_friendly_names")
    -- assert(loadScript("/WIDGETS/_libs/table_explorer.lua"))().print(log_file_list_friendly_names, "log_file_list_friendly_names")
    -- m_tables.print(log_file_list_fullinfo, "log_file_list_fullinfo")
    -- assert(loadScript("/WIDGETS/_libs/table_explorer.lua"))().print(log_file_list_fullinfo, "log_file_list_fullinfo")
end

local function filter_log_file_list(filter_model_name, need_update)
    log("need to filter by: [%s] [%s]", filter_model_name, need_update)

    local have_visibles = false
    log_file_list_fullinfo[1].is_visible = false

    for i = 1, #log_file_list_fullinfo do
        local log_file_info = log_file_list_fullinfo[i]
        local modelName, year, month, day, hour, min, sec = parse_file_name(log_file_info.file_name)

        local is_model_name_needed
        if filter_model_name == nil or string.sub(filter_model_name, 1, 2) == "--" then
            is_model_name_needed = true
        else
            is_model_name_needed = (modelName == filter_model_name)
        end

        if is_model_name_needed and log_file_info.file_name~="---" then
            log("filter_log_file_list: [%s] - OK (%s)", log_file_info.file_name, filter_model_name)
            log_file_info.is_visible = true
            have_visibles = true
        else
            log("filter_log_file_list: [%s] - FILTERED-OUT (filters:%s) (model_name_ok:%s)", log_file_info.file_name, filter_model_name, is_model_name_needed)
            log_file_info.is_visible = false
        end

    end

    log_file_list_fullinfo[1].is_visible = (have_visibles==false)
end

local function select_first_visible_log_file()
    for i = 1, #log_file_list_fullinfo do
        if log_file_list_fullinfo[i].is_visible then
            onLogFileChange(i)
            return
        end
    end
    onLogFileChange(1) -- the "---" entry
end

local splash_start_time = 0

local function state_SPLASH_INIT(event, touchState)
    log("state_SPLASH_INIT")
    lvgl.clear()

    lvgl.build({
        {type="rectangle", x=0, y=0, w=LCD_W, h=LCD_H, color=BLACK, filled=true},
        {type="image",     x=0, y=0, w=LCD_W, h=LCD_H, file=APP_DIR.."/img/bg1.png"},
    })

    state = STATE.SPLASH
    return 0
end

local function build_ui_topbar(prev_state, next_state, title_txt, subtitle_txt)
    lvgl.clear()
    title_txt = title_txt or ("Log Viewer 2" .. "   (v" .. app_ver .. ")")
    subtitle_txt = subtitle_txt or  "---"
    local pg
    if prev_state == nil and next_state == nil then
        pg = lvgl.page({title=title_txt, subtitle=subtitle_txt, scrollDir=lvgl.SCROLL_OFF,
            backButton=false,
        })
    else
        pg = lvgl.page({title=title_txt, subtitle=subtitle_txt, scrollDir=lvgl.SCROLL_OFF,
            backButton=false,
            prevButton={press=function() state = prev_state end},
            nextButton={press=function() state = next_state end},
        })
    end
    return pg


end

local function buildUiProgress(panel, x,y, w, h, percentFunc)
    local bProg = panel.box({x=x, y=y})
    -- bProg:label({ x=5, y=0, text=function() return string.format("Parsing Field %d: ", i) end})
    bProg:rectangle({ x=1, y=1, size=function() return (w -2) * percentFunc(), h-2 end, rounded=5, filled=true, color=TEXT_INVERTED_BGCOLOR })
    bProg:rectangle({ x=0, y=0, w=w, h=h, rounded=5, filled=false, color=TEXT_COLOR})
end

local function state_SPLASH(event, touchState)

    if splash_start_time == 0 then
        splash_start_time = getTime()
    end
    local elapsed = getTime() - splash_start_time;
    --log('elapsed: %d (t.durationMili: %d)', elapsed, splash_start_time)
    local elapsedMili = elapsed * 10;
    -- was 1500, but most the time will go anyway from the load of the scripts
    if (elapsedMili >= SPLASH_INTERVAL) then
        state = STATE.SELECT_INDEX_TYPE_INIT
    end

    return 0
end

local function is_any_log_exist()
    for fn in dir("/LOGS") do
        if parse_file_name(fn) ~= nil then
            return true
        end
    end
    return false
end

local function state_NO_LOGS_INIT(event, touchState)
    log("state_NO_LOGS_INIT: no logs in /LOGS")

    -- next button re-checks the folder
    local mainBox = build_ui_topbar(STATE.SPLASH_INIT, STATE.SELECT_INDEX_TYPE_INIT, nil, "")

    local info_color = lcd.RGB(30, 150, 230)
    local card_color = lcd.RGB(30, 34, 42)
    local muted_color = lcd.RGB(150, 160, 175)
    mainBox:build({
        {type="rectangle", x=0, y=0, w=LCD_W, h=LCD_H, filled=true, color=BLACK},
        {type="rectangle", x=20*lvSCALE, y=20*lvSCALE, w=LCD_W-40*lvSCALE, h=120*lvSCALE, rounded=16, filled=true, color=card_color},
        {type="rectangle", x=44*lvSCALE, y=50*lvSCALE, w=56*lvSCALE, h=56*lvSCALE, rounded=28, filled=false, thickness=3, color=info_color},
        {type="rectangle", x=69*lvSCALE, y=62*lvSCALE, w=6*lvSCALE, h=6*lvSCALE, rounded=3, filled=true, color=WHITE},
        {type="rectangle", x=69*lvSCALE, y=73*lvSCALE, w=6*lvSCALE, h=20*lvSCALE, rounded=2, filled=true, color=WHITE},
        {type="label", x=122*lvSCALE, y=44*lvSCALE, font=BOLD+FS.FONT_12, color=WHITE, text="No log exist in log folder"},
        {type="label", x=122*lvSCALE, y=84*lvSCALE, font=FS.FONT_8, color=muted_color, text="Record a flight, then come back"},
    })

    state = STATE.NO_LOGS
    return 0
end

local function state_NO_LOGS(event, touchState)
    if event == EVT_VIRTUAL_PREV_PAGE then
        state = STATE.SPLASH_INIT
    elseif event == EVT_VIRTUAL_NEXT_PAGE then
        state = STATE.SELECT_INDEX_TYPE_INIT
    end
    return 0
end

local function state_SELECT_INDEX_TYPE_INIT(event, touchState)
    log("state_SELECT_INDEX_TYPE_init()")

    log_file_list_raw = {}
    log_file_list_raw_idx = -1
    filename = nil

    if not is_any_log_exist() then
        state = STATE.NO_LOGS_INIT
        return 0
    end
    state = STATE.SELECT_INDEX_TYPE

    local mainBox = build_ui_topbar(STATE.SPLASH_INIT, STATE.INDEX_FILES_INIT, nil, "Indexing selection")


    mainBox:build({
        -- {type="label", x=10*lvSCALE, y=10*lvSCALE, text="Indexing selection"},

        {type="button", x=90*lvSCALE, y=10*lvSCALE, w=320*lvSCALE, h=45*lvSCALE, text="Last Flight (fast)", press=
            function()
                log("onButtonIndexTypeLastFlight")
                index_type = INDEX_TYPE.LAST_ONE
                state = STATE.INDEX_FILES_INIT
            end
        },
        {type="button", x=90*lvSCALE, y=60*lvSCALE, w=320*lvSCALE, h=45*lvSCALE, text="Index Last Day", press=
            function()
                log("onButtonIndexTypeToday")
                index_type = INDEX_TYPE.TODAY;
                state = STATE.INDEX_FILES_INIT;
            end
        },
        {type="button", x=90*lvSCALE, y=110*lvSCALE, w=320*lvSCALE, h=45*lvSCALE, text="Index Last 10 Flights", press=
            function()
                log("onButtonIndexTypeLast10Flights")
                index_type = INDEX_TYPE.LAST_10
                state = STATE.INDEX_FILES_INIT;
            end
        },
        {type="button", x=90*lvSCALE, y= 160*lvSCALE, w=320*lvSCALE, h=45*lvSCALE, text="Index All Flights (slow)", press=
            function()
                log("onButtonIndexTypeAll")
                index_type = INDEX_TYPE.ALL
                state = STATE.INDEX_FILES_INIT
            end
        },

    })

    return 0
end

local function state_SELECT_INDEX_TYPE(event, touchState)
    if event == EVT_VIRTUAL_NEXT_PAGE then
        state = STATE.INDEX_FILES_INIT
        return 0
    end

    return 0
end

-- build csv file
local function state_INDEX_FILES_INIT(event, touchState)
    log("state_INDEX_FILES_INIT()")

    local mainBox = build_ui_topbar(nil, nil, nil, "Analyzing & Indexing files...")

    mainBox:build({
        -- {type="label", x=5, y=30, font=BOLD+FS.FONT_8, text="Analyzing & indexing files"},
        {type="label", x=20*lvSCALE, y=60*lvSCALE,  font=FS.FONT_8, text=function() return string.format("indexing files: (%d/%d)", log_file_list_raw_idx, #log_file_list_raw) end},
        {type="label", x=20*lvSCALE, y=120*lvSCALE, font=FS.FONT_8, text=function() return string.format("* %s", filename) end},
    })

    buildUiProgress(mainBox, 20*lvSCALE, 60*lvSCALE, LCD_W-10*lvSCALE-20*lvSCALE, 16*lvSCALE,
        function()
            local current = log_file_list_raw_idx
            local total = #log_file_list_raw
            local pct = (total>0) and (current / total) or 0
            -- log("buildUiProgress: %d / %d = %.2f", current, total, pct)
            return pct
        end
    )

    state = STATE.INDEX_FILES
    return 0
end

local function state_INDEX_FILES(event, touchState)
    if event == EVT_VIRTUAL_EXIT or event == EVT_VIRTUAL_PREV_PAGE then
        state = STATE.SELECT_INDEX_TYPE_INIT
        return 0
    end

    -- start init
    --log("read_and_index_file_list(%d, %d)", log_file_list_raw_idx, #log_file_list_raw)
    if (#log_file_list_raw == 0) then
        log("state_INDEX_FILES: init")
        filename = "reading log files list..."
        m_index_file.indexInit()
        log_file_list_raw = get_log_files_list()
        log_file_list_raw_idx = 0
        m_index_file.indexRead()
        if #log_file_list_raw == 0 then
            log("state_INDEX_FILES: no log files found")
            state = STATE.SELECT_FILE_INIT
        end
        return 0
    end

    for i = 1, 10, 1 do
        log_file_list_raw_idx = log_file_list_raw_idx + 1
        filename = log_file_list_raw[log_file_list_raw_idx]
        if filename ~= nil then

            log("log file: (%d/%d) %s (detecting...)", log_file_list_raw_idx, #log_file_list_raw, filename)

            local modelName, year, month, day, hour, min, sec = parse_file_name(filename)
            if modelName == nil then
                log("log file: (%d/%d) %s (model_name=nil)", log_file_list_raw_idx, #log_file_list_raw, filename)
                goto continue
            end
            --log("log file: %s (is csv)", fileName)
            local model_day = string.format("%s-%s-%s", year, month, day)

            -- read file
            local is_new, start_time, end_time, total_seconds, total_lines, start_index, col_with_data_str, all_col_str = m_index_file.getFileDataInfo(filename)

            --log("read_and_index_file_list: total_lines: %s, total_seconds: %s, col_with_data_str: [%s], all_col_str: [%s]", total_lines, total_seconds, col_with_data_str, all_col_str)
            log("read_and_index_file_list: total_seconds: %s", total_seconds)
            m_tables.list_ordered_insert(model_name_list, modelName, compare_names, 2)
            m_tables.list_ordered_insert(date_list, model_day, compare_dates_inc, 2)

            -- due to cpu load, early exit
            if is_new then
                collectgarbage("collect")
                return 0
            end
        end

        if log_file_list_raw_idx >= #log_file_list_raw then
            collectgarbage("collect")
            state = STATE.SELECT_FILE_INIT
            return 0
        end
        :: continue ::
    end

    collectgarbage("collect")
    if event == EVT_VIRTUAL_EXIT or event == EVT_VIRTUAL_PREV_PAGE then
        state = STATE.SELECT_INDEX_TYPE_INIT
        return 0
    end
    return 0
end

local function state_SELECT_FILE_INIT(event, touchState)
    log("state_SELECT_FILE_INIT")

    create_log_file_list()
    filter_log_file_list(nil, false)

    -- if #log_file_list_fullinfo < 2 then
    --     log("state_SELECT_FILE_INIT: no log files found, going back to index type selection")
    --     state = STATE.SELECT_INDEX_TYPE_INIT
    --     return 0
    -- end
    -- onLogFileChange(2)
    select_first_visible_log_file()

    local mainBox = build_ui_topbar(STATE.SELECT_INDEX_TYPE_INIT, STATE.SELECT_SENSORS_INIT, nil, "Flight Chooser...")

    mainBox:build({
        -- model
        { type="setting", x=0, y=10*lvSCALE,
            children={
                { type="label", x=5*lvSCALE, y=0, text="Model" },
                { type = "choice", x=90*lvSCALE, w=380*lvSCALE, title = "Model",
                    popupWidth = 300*lvSCALE,
                    values = model_name_list,
                    get = function() return filter_model_name_idx; end,
                    set = function(i)
                        log("Selected model-summary: %d", i)
                        log("Selected model-summary: %s", model_name_list[i])
                        filter_model_name = model_name_list[i]
                        filter_model_name_idx = i
                        log("Selected model-name: " .. filter_model_name)
                        filter_log_file_list(filter_model_name, true)
                        select_first_visible_log_file()
                    end ,
                },
            }
        },

        -- file
        { type="setting", x=0, y=50*lvSCALE,
            children={
                {type="label", x=5*lvSCALE, y=0, text="Logfile" },
                { type = "choice", x=90*lvSCALE, w=380*lvSCALE, title = "Logfile",
                    popupWidth = 400*lvSCALE,
                    values = log_file_list_friendly_names,
                    get = function()
                        -- log("filename_idx: %s, %s", filename_idx, log_file_list_fullinfo[filename_idx].file_name)
                        return filename_idx
                    end,
                    set = function(i)
                        onLogFileChange(i)
                    end,
                    filter=function(n)
                        local is_visible = log_file_list_fullinfo[n].is_visible
                        -- log("dd-filter: %d, %s --> %s", n, log_file_list_friendly_names[n], is_visible)
                        return is_visible
                    end
                },
            }
        },

        -- Accuracy
        { type="setting", x=0, y=90*lvSCALE,
            children={
                { type="label", x=5*lvSCALE, y=0, text="Accuracy" },
                { type = "choice", x=90*lvSCALE, w=380*lvSCALE, title = "Accuracy",
                    popupWidth = 300*lvSCALE,
                    values = {
                        "1/1 (accurate, read every line)",
                        "1/2 (every 2nd line)",
                        "1/5 (every 5th line)",
                        "1/10 (fast, every 10th line)"
                    },
                    get = function() return accuracy_idx end,
                    set = function(i)
                        accuracy_idx = i
                        onAccuracyChange(i)
                    end ,
                },
            }
        },

        {type="label", x=5*lvSCALE, y=140*lvSCALE, font=FS.FONT_8, text="File info:"},
        {type="label", x=100*lvSCALE, y=140*lvSCALE, font=FS.FONT_8,
            text=function()
                return string.format("%s sec \n%s log lines", file_data_info.total_seconds or "0", file_data_info.total_lines or "0")
            end
        },
        {type="label", x=100*lvSCALE, y=185*lvSCALE, font=FS.FONT_6,
            text=function()
                return string.format("sensors: %s", file_data_info.col_with_data_str or "<no data avaiable>")
            end
        },

    })




    accuracy_idx = 1
    onAccuracyChange(1)

    filter_log_file_list(filter_model_name, true)

    state = STATE.SELECT_FILE
    return 0
end


local function state_SELECT_FILE(event, touchState)
    -- ## file selected
    if event == EVT_VIRTUAL_PREV_PAGE then
        log("state_SELECT_SENSORS_refresh EVT_VIRTUAL_PREV_PAGE")
        state = STATE.SELECT_INDEX_TYPE_INIT
        return 0

    elseif event == EVT_VIRTUAL_NEXT_PAGE or index_type == INDEX_TYPE.LAST_ONE then
        log("state_SELECT_FILE_refresh --> EVT_VIRTUAL_NEXT_PAGE: filename: %s", filename)
        if filename == "not found" or filename == "---" then
            m_log.warn("state_SELECT_FILE_refresh: trying to next-page, but no logfile available, ignoring.")
            return 0
        end

        state = STATE.SELECT_SENSORS_INIT
        return 0
    end

    return 0
end

local function colWithData2ColByHeader(colWithDataIdx)
    local sensorName = columns_with_data[colWithDataIdx]
    local colByHeaderId = 0
    -- log("colWithData2ColByHeader: byData     - idx: %d, name: %s", colWithDataIdx, sensorName)
    -- log("#columns_by_header: %d", #columns_by_header)
    for i = 1, #columns_by_header do
        if columns_by_header[i] == sensorName then
            colByHeaderId = i
            log("colWithData2ColByHeader: byHeader - colId: %d, name: %s", colByHeaderId, columns_by_header[colByHeaderId])
            return colByHeaderId
        end
    end
    -- log("colWithData2ColByHeader(%s) failed to find entry", colWithDataIdx)
    return -1
end

local function get_combo_idx_by_name(sensor_name)
    for i = 1, #columns_with_data do
        if string.sub(columns_with_data[i], 1, #sensor_name) == sensor_name then
            return i
        end
    end
    log("get_combo_idx_by_name(%s): not found", sensor_name)
    return 1 -- fallback to "---"
end

local function set_field_by_id(field_num, sensor_idx)
    log("setting filed[%s] <-- %s %s", field_num, sensor_idx, "aa")
    sensorsComboProp[field_num].idx = sensor_idx
    sensorsComboProp[field_num].colId = colWithData2ColByHeader(sensorsComboProp[field_num].idx)
end

local function set_field(field_num, sensor)
    if type(sensor) == "number" then
        set_field_by_id(field_num, sensor)
    else
        -- set_field_by_sensor_name
        local sensor_name = sensor
        log("setting filed[%s], name:%s", field_num, sensor_name)
        local idx = get_combo_idx_by_name(sensor_name)
        set_field_by_id(field_num, idx)
    end
end

local function prepare_sensors_combo_data()
    if sensorsComboProp[1].idx ~= 1 or sensorsComboProp[2].idx ~= 1 or sensorsComboProp[3].idx ~= 1 or sensorsComboProp[4].idx ~= 1 then
        log("state_SELECT_SENSORS_INIT --> sensors already selected, skipping refresh")
        return -- keep the last selection
    end
    log("state_SELECT_SENSORS_INIT --> prepare_sensors_combo_data, refreshing combo data with columns_with_data")

    for i = 1, 4, 1 do
        if i < #columns_with_data then
            set_field_by_id(i, i + 1)
            log("Field %d. sensors is: %s", i, columns_with_data[i])
        else
            set_field_by_id(i, 1)
        end
        log("state_SELECT_SENSORS_INIT [%d]=%d (total-sens: %d)", i , sensorsComboProp[i].idx, #columns_with_data)
    end
end

local function state_SELECT_SENSORS_INIT()
    log("state_SELECT_SENSORS_INIT")

    -- select default sensor
    prepare_sensors_combo_data()

    current_option = 1

    local mainBox = build_ui_topbar(STATE.SELECT_FILE_INIT, STATE.READ_FILE_DATA_INIT, filename, "Sensors selection...")

    mainBox:build({
        { type="setting", x=0, y=10*lvSCALE,
            children={
                { type="label", x=5*lvSCALE, y=3*lvSCALE, text="Field 1" },
                { type = "choice", x=70*lvSCALE, y=0, w=120*lvSCALE, title = "Field 1",
                    values = columns_with_data,
                    get = function() return sensorsComboProp[1].idx; end,
                    set = function(i)
                        log("Selected model-summary: i=%s, name=%s", i, columns_with_data[i])
                        local var1 = columns_with_data[i]
                        log("Selected var1: %s", var1)
                        -- sensorsComboProp[1].idx = i
                        -- sensorsComboProp[1].colId = colWithData2ColByHeader(i)
                        set_field_by_id(1, i)
                    end ,
                },
            }
        },
        { type="setting", x=0, y=50*lvSCALE,
            children={
                { type="label", x=5*lvSCALE, y=3*lvSCALE, text="Field 2" },
                { type = "choice", x=70*lvSCALE, y=0, w=120*lvSCALE, title = "Field 2",
                    values = columns_with_data,
                    get = function() return sensorsComboProp[2].idx; end,
                    set = function(i)
                        log("Selected model-summary: i=%s, name=%s", i, columns_with_data[i])
                        local var1 = columns_with_data[i]
                        log("Selected var1: %s", var1)
                        set_field_by_id(2, i)
                    end ,
                },
            }
        },
        { type="setting", x=0, y=90*lvSCALE,
            children={
                { type="label", x=5*lvSCALE, y=3*lvSCALE, text="Field 3" },
                { type = "choice", x=70*lvSCALE, y=0, w=120*lvSCALE, title = "Field 3",
                    values = columns_with_data,
                    get = function() return sensorsComboProp[3].idx; end,
                    set = function(i)
                        log("Selected model-summary: i=%s, name=%s", i, columns_with_data[i])
                        local var1 = columns_with_data[i]
                        log("Selected var1: %s", var1)
                        set_field_by_id(3, i)
                    end ,
                },
            }
        },
        { type="setting", x=0, y=130*lvSCALE,
            children={
                { type="label", x=5*lvSCALE, y=3*lvSCALE, text="Field 4" },
                { type = "choice", x=70*lvSCALE, y=0, w=120*lvSCALE, title = "Field 4",
                    values = columns_with_data,
                    get = function() return sensorsComboProp[4].idx; end,
                    set = function(i)
                        log("Selected model-summary: i=%s, name=%s", i, columns_with_data[i])
                        local var1 = columns_with_data[i]
                        log("Selected var1: %s", var1)
                        set_field_by_id(4, i)
                    end ,
                },
            }
        },

    })

    local preset_w = LCD_W/2 + 20*lvSCALE

    lvgl.label({x=LCD_W-preset_w-10*lvSCALE, y=25*lvSCALE, text="Presets...", font=BOLD})
    local b = lvgl.rectangle({x=LCD_W-preset_w-5*lvSCALE, y=50*lvSCALE, w=preset_w, h=LCD_H - 50*lvSCALE, filled=false, rounded=6, scrollDir=lvgl.SCROLL_VER})

    local user_presets_path = APP_DIR .. "/presets_user.lua"
    local fields_presets
    if io.open(user_presets_path, "r") ~= nil then
        log("loading user presets from: %s", user_presets_path)
        fields_presets = loadScript(user_presets_path, "btd")()
    else
        fields_presets = loadScript(APP_DIR .. "/presets.lua", "btd")()
    end

    for i = 1, #fields_presets do
        local p = fields_presets[i]
        b:button({
            x=10, y=10*lvSCALE+(i-1)*50*lvSCALE,
            w=preset_w-20*lvSCALE, h=45*lvSCALE, text=p.text,
            press=function()
                set_field(1, p.fields[1])
                set_field(2, p.fields[2])
                set_field(3, p.fields[3])
                set_field(4, p.fields[4])
                -- for f = 1, 4 do
                --     if type(p.fields[f]) == "number" then
                --         set_field_by_id(f, p.fields[f])
                --     else
                --         set_field_by_sensor_name(f, p.fields[f])
                --     end
                -- end
            end
        })
    end

    state = STATE.SELECT_SENSORS
    return 0
end

local function state_SELECT_SENSORS(event, touchState)
    if event == EVT_VIRTUAL_PREV_PAGE then
        log("state_SELECT_SENSORS_refresh EVT_VIRTUAL_PREV_PAGE")
        state = STATE.SELECT_FILE_INIT
        return 0

    elseif event == EVT_VIRTUAL_NEXT_PAGE then
        state = STATE.READ_FILE_DATA_INIT
        return 0
    end

    return 0
end

local function state_READ_FILE_DATA_INIT(event, touchState)
    log("state_READ_FILE_DATA_INIT")

    local mainBox = build_ui_topbar(nil, nil, filename, "Reading file data...")

    mainBox:build({
        -- {type="label", x=5*lvSCALE, y=25*lvSCALE, text="Reading data from file...", font=BOLD},
        {type="label", x=20*lvSCALE, y=60*lvSCALE, text=function() return string.format("Reading line: %s", lines) end},
    })
    buildUiProgress(mainBox, 20*lvSCALE,60*lvSCALE, LCD_W-10*lvSCALE-20*lvSCALE, 16*lvSCALE,
        function()
            local current = lines
            local total = current_session.total_lines
            local pct = (total>0) and (current / total) or 0
            -- log("buildUiProgress: %d / %d = %.2f", current, total, pct)
            return pct
        end
    )

    -- log("state_READ_FILE_DATA_INIT: %d / %d = %.2f", lines, current_session.total_lines, pct)

    -- local y = 85
    -- local dy = 25
    -- for i = 1, 4, 1 do
    --     local bField = mainBox:box({x=0, y=y+dy*(i-1), })
    --     bField:label({ x=5, y=0, text=function() return string.format("Parsing Field %d: ", i) end})
    --     buildUiProgress(bField, 140*lvSCALE,0, LCD_W-10*lvSCALE-140*lvSCALE, 16*lvSCALE,
    --         function()
    --             local pct
    --             -- log("conversionSensorId: %s == i:%s",conversionSensorId, i)
    --             if conversionSensorId == i then
    --                 local current = log_file_list_raw_idx
    --                 local total = #log_file_list_raw
    --                 pct = (total>0) and (current / total) or 0
    --                 log("buildUiProgress: %d / %d = %.2f", current, total, pct)
    --             elseif conversionSensorId > i then
    --                 pct = 1
    --             else
    --                 pct = 0
    --             end
    --             log("buildUiProgress: conversionSensorId: %s, pct:  / %.2f", conversionSensorId, pct)
    --             return pct
    --         end
    --     )
    -- end

    for sensIdx = 1, 4, 1 do
        _clz_sens_data[sensIdx] = assert(loadScript(APP_DIR.."/clz_sens_data.lua", "btd"))(APP_DIR, m_log, app_name, m_utils, m_tables, m_lib_file_parser)
        -- _clz_sens_data[sensIdx] = require(APP_DIR.."/clz_sens_data.lua")(m_log, app_name, m_utils, m_tables, m_lib_file_parser)
        log("_lineData1: %s", _clz_sens_data[sensIdx].kind)

        _clz_sens_data[sensIdx].init(
                sensIdx,
                sensorsComboProp[sensIdx].colId,
                columns_with_data[sensorsComboProp[sensIdx].idx]
        )

    end

    state = STATE.READ_FILE_DATA
    return 0
end

local function readFilesToValues()
    if hFile == nil then
        buffer = ""
        hFile = io.open("/LOGS/" .. filename, "r")
        io.seek(hFile, current_session.startIndex)
        index = current_session.startIndex
        valPos = 0
        lines = 0
        log(string.format("current_session.total_lines: %d", current_session.total_lines))
    end

    local read = io.read(hFile, heap)
    if read == "" then
        io.close(hFile)
        hFile = nil
        return true
    end

    buffer = buffer .. read
    local i = 0

    for line in string_gmatch(buffer, "([^\n]+)\n") do
        if math.fmod(lines, skipLines) == 0 then
            local lineVals = m_utils.split(line)
            --log(string.format("readFilesToValue: 1: %s, 2: %s, 3: %s, 4: %s, line: %s", vals[1], vals[2], vals[3], vals[4], line))

            for sensIdx = 1, 4, 1 do
                conversionSensorId = sensIdx
                _clz_sens_data[sensIdx].addValFromLine(lineVals)
            end
            valPos = valPos + 1
        end

        lines = lines + 1
        if lines > current_session.total_lines then
            io.close(hFile)
            hFile = nil
            return true
        end
        i = i + string.len(line) + 1 --dont forget the newline ;)
    end

    buffer = string.sub(buffer, i + 1) --dont forget the newline ;
    index = index + heap
    io.seek(hFile, index)
    return false
end

local function state_READ_FILE_DATA(event, touchState)
    if event == EVT_VIRTUAL_EXIT or event == EVT_VIRTUAL_PREV_PAGE then
        -- a stale open handle would make the next read resume mid-file
        if hFile ~= nil then
            io.close(hFile)
            hFile = nil
        end
        state = STATE.SELECT_SENSORS_INIT
        return 0
    end

    -- fill sens_data values[]
    local is_done = readFilesToValues()
    if is_done then
        conversionSensorId = 0
        state = STATE.PARSE_DATA
    end

    return 0
end

local function state_PARSE_DATA(event, touchState)
    if event == EVT_VIRTUAL_EXIT or event == EVT_VIRTUAL_PREV_PAGE then
        state = STATE.SELECT_SENSORS_INIT
        return 0
    end

    local cnt = 0

    -- prepare
    log("state_PARSE_DATA_refresh: conversionSensorId: %d", conversionSensorId)
    --log("PARSE_DATA: %d. %s >= %s", conversionSensorId, sensorsComboProp[conversionSensorId].idx, FIRST_VALID_COL)

    local isDone1 = _clz_sens_data[1].calcMinMax()
    local isDone2 = _clz_sens_data[2].calcMinMax()
    local isDone3 = _clz_sens_data[3].calcMinMax()
    local isDone4 = _clz_sens_data[4].calcMinMax()
    if isDone1 == false or isDone2 == false or isDone3 == false or isDone4 == false then
        log("state_PARSE_DATA_refresh: isDone1 == false")
        return 0
    end
    log("state_PARSE_DATA_refresh: isDone1 == true")

    local fileTime = m_lib_file_parser.getTotalSeconds(current_session.endTime) - m_lib_file_parser.getTotalSeconds(current_session.startTime)
    local graphTimeBase = valPos / fileTime

    _clz_graph = assert(loadScript(APP_DIR.."/clz_graph.lua", "btd"))(APP_DIR, m_log, app_name, m_utils, m_tables, m_lib_file_parser, app_ver)
    -- _clz_graph = require(APP_DIR.."/clz_graph.lua")(m_log, app_name, m_utils, m_tables, m_lib_file_parser, app_ver)
    log("_clz_graph: %s", _clz_graph.kind)

    _clz_graph.init( graphTimeBase, _clz_sens_data[1], _clz_sens_data[2], _clz_sens_data[3], _clz_sens_data[4], string.format("%s", filename or "---") )

    state = STATE.SHOW_GRAPH_INIT
    return 0
end

local function state_SHOW_GRAPH_INIT()
    _clz_graph.state_SHOW_GRAPH_INIT()
    state = STATE.SHOW_GRAPH
    return 0
end

local function state_SHOW_GRAPH(event, touchState)
    if event == EVT_VIRTUAL_EXIT or event == EVT_VIRTUAL_PREV_PAGE then
        state = STATE.SELECT_SENSORS_INIT
        return 0
    end

    _clz_graph.state_SHOW_GRAPH(event, touchState)
    return 0
end

function M.init()
end

function M.run(event, touchState)
    if event == nil then
        error("Cannot be run as a model script!")
        return 2
    end

    --log("run() ---------------------------")
    --log("event: %s", event)


    if state == STATE.SPLASH_INIT then
        --log("STATE.SPLASH")
        return state_SPLASH_INIT()
    elseif state == STATE.SPLASH then
        --log("STATE.SPLASH")
        return state_SPLASH()

    elseif state == STATE.SELECT_INDEX_TYPE_INIT then
        log("STATE.SELECT_INDEX_TYPE_INIT")
        return state_SELECT_INDEX_TYPE_INIT(event, touchState)

    elseif state == STATE.NO_LOGS_INIT then
        return state_NO_LOGS_INIT(event, touchState)

    elseif state == STATE.NO_LOGS then
        return state_NO_LOGS(event, touchState)

    elseif state == STATE.SELECT_INDEX_TYPE then
        -- log("STATE.state_SELECT_INDEX_TYPE")
        return state_SELECT_INDEX_TYPE(event, touchState)

    elseif state == STATE.INDEX_FILES_INIT then
        log("STATE.INDEX_FILES_INIT")
        return state_INDEX_FILES_INIT(event, touchState)

    elseif state == STATE.INDEX_FILES then
        log("STATE.INDEX_FILES")
        return state_INDEX_FILES(event, touchState)

    elseif state == STATE.SELECT_FILE_INIT then
        log("STATE.SELECT_FILE_INIT")
        return state_SELECT_FILE_INIT(event, touchState)

    elseif state == STATE.SELECT_FILE then
        -- log("STATE.state_SELECT_FILE_refresh")
        return state_SELECT_FILE(event, touchState)

    elseif state == STATE.SELECT_SENSORS_INIT then
        log("STATE.SELECT_SENSORS_INIT")
        return state_SELECT_SENSORS_INIT()

    elseif state == STATE.SELECT_SENSORS then
        -- log("STATE.SELECT_SENSORS")
        return state_SELECT_SENSORS(event, touchState)

    elseif state == STATE.READ_FILE_DATA_INIT then
        log("STATE.READ_FILE_DATA")
        return state_READ_FILE_DATA_INIT(event, touchState)

    elseif state == STATE.READ_FILE_DATA then
        log("STATE.READ_FILE_DATA")
        return state_READ_FILE_DATA(event, touchState)

    elseif state == STATE.PARSE_DATA then
        log("STATE.PARSE_DATA")
        return state_PARSE_DATA(event, touchState)

    elseif state == STATE.SHOW_GRAPH_INIT then
        log("STATE.SHOW_GRAPH_INIT")
        return state_SHOW_GRAPH_INIT()
    elseif state == STATE.SHOW_GRAPH then
        -- log("STATE.SHOW_GRAPH")
        return state_SHOW_GRAPH(event, touchState)

    end

    --impossible state
    error("Something went wrong with the script!")
    lvgl.box({x=0, y=0, w=LCD_W, h=LCD_H, color=RED, filled=true})
    return 2
end

return M
