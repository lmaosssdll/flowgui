
local FLOWUI_URL = "https://raw.githubusercontent.com/lmaosssdll/flowgui/refs/heads/main/flowui_fixed.luau"

local function gget(name) return rawget(_G, name) end

PENA_FLOWUI = nil

do
    -- диагностика: видно в lua console чита и в dev-консоли (F9).
    -- Локал внутри do-блока, чтобы не тратить лимит 200 локалов чанка.
    local function flog(msg)
        pcall(function()
            if client and client.log then client.log("[pena] " .. msg) end
        end)
        pcall(print, "[pena] " .. msg)
    end

    local game    = gget("game")
    local loadstr = gget("loadstring") or gget("load")
    if game == nil or loadstr == nil or type(game.HttpGet) ~= "function" then
        flog("FlowUI off: в среде нет game/loadstring/HttpGet — встроенное меню чита")
    else
        ------------------------------------------------------------------
        -- 1. Скачивание исходника библиотеки (3 попытки)
        ------------------------------------------------------------------
        local src = nil
        local lastErr = nil
        for attempt = 1, 3 do
            local ok, res = pcall(function()
                return game:HttpGet(FLOWUI_URL)
            end)
            if ok and type(res) == "string" and #res > 1000 then
                src = res
                break
            end
            lastErr = ok and ("пустой ответ (тип " .. type(res)
                .. ", длина " .. tostring(type(res) == "string" and #res or 0) .. ")") or res
            flog("FlowUI: скачивание " .. attempt .. "/3 не удалось (" .. tostring(lastErr) .. ")")
            pcall(function()
                local taskg, wg = gget("task"), gget("wait")
                if taskg and taskg.wait then taskg.wait(1.5) elseif wg then wg(1.5) end
            end)
        end

        ------------------------------------------------------------------
        -- 1a. Пробы среды. В penablox RECODE сборка окна FlowUI падает
        --     внутри движка: ReplicatedStorage.SharedEngine.o.co:4:
        --       invalid argument #2 to 'insert' (number expected, got table)
        --     Известные механизмы (оба воспроизведены на эмуляции):
        --       а) движковая обёртка table.insert не поддерживает форму
        --          insert(t, v): 2-арг вызов уходит в движок как
        --          insert(t, v, nil) и position=v(таблица) → ошибка выше;
        --       б) TweenService:Create внутри движка вставляет твины
        --          keyed-инсертом: insert(active, target, tween), где
        --          target — прокси-инстанс (таблица) → та же ошибка.
        --     Пробуем обе операции по-настоящему и патчим ИСХОДНИК
        --     FlowUI только там, где среда реально сломана.
        ------------------------------------------------------------------
        if src ~= nil then
            -- проба A: table.insert(t, значение-таблица) — форма (t, v)
            local okIns, errIns = pcall(function()
                local t = {}
                local marker = {}
                table.insert(t, marker)
                if t[1] ~= marker then
                    error("insert(t, v) не дописал значение в конец", 0)
                end
            end)
            if not okIns then
                flog("FlowUI: проба table.insert(t, v) провалена ("
                    .. tostring(errIns) .. ") — включаю шим вставок")
                src = src:gsub("table%.insert%(", "__penaSafeInsert(")
                src = "local __penaSafeInsert = function(t, a, b) "
                    .. "if b == nil then t[#t + 1] = a else table.insert(t, a, b) end end\n"
                    .. src
            end

            -- проба B: TweenService:Create(inst, info, props)
            local okTween, errTween = pcall(function()
                local TS = game:GetService("TweenService")
                local f = Instance.new("Frame")
                local info = TweenInfo.new(0.1)
                local tw = TS:Create(f, info, { BackgroundTransparency = 1 })
                if type(tw) == "table" and tw.Play then tw:Play() end
            end)
            if not okTween then
                flog("FlowUI: проба TweenService:Create провалена ("
                    .. tostring(errTween) .. ") — отключаю анимации (мгновенная установка свойств)")
                src = src:gsub(
                    "local function tween%(object, props, duration, style, direction, raw%)",
                    "local function tween(object, props, duration, style, direction, raw) duration = 0")
            end
        end

        ------------------------------------------------------------------
        -- 1б. Загрузка (компиляция + запуск) библиотеки (3 попытки)
        ------------------------------------------------------------------
        local Library = nil
        lastErr = nil
        for attempt = 1, 3 do
            local ok, res
            if src == nil then
                ok, res = false, "исходник не скачался"
            else
                ok, res = pcall(function()
                    return loadstr(src, "=FlowUI")()
                end)
            end
            if ok and type(res) == "table" then
                Library = res
                break
            end
            lastErr = ok and ("результат типа " .. type(res)) or res
            flog("FlowUI: попытка " .. attempt .. "/3 не удалась (" .. tostring(lastErr) .. ")")
            pcall(function()
                local taskg, wg = gget("task"), gget("wait")
                if taskg and taskg.wait then taskg.wait(1.5) elseif wg then wg(1.5) end
            end)
        end

        if Library == nil then
            flog("FlowUI off: библиотека не загрузилась — встроенное меню чита")
        else
            ------------------------------------------------------------------
            -- 2. Сборка окна и всех секций (любая ошибка -> откат на чит)
            ------------------------------------------------------------------
            local okW, errW = pcall(function()
                local Window = Library:CreateWindow({
                    Name            = "never.win",
                    Title           = "never.win",
                    LoadingSubtitle = "some sh!t",
                    Theme           = "Gold",
                    ToggleUIKeybind = "RightControl",
                })
                local Tab = Window:Tab({
                    Name = "pena ULTIMATE",
                    Icon = "crosshair",
                    Desc = "one-file HVH suite",
                })

                ------------------------------------------------------------------
                -- Реестр виджетов: имя -> { get, set, kind }
                ------------------------------------------------------------------
                local registry  = {}
                local reg_order = {}

                ------------------------------------------------------------------
                -- base64 (без зависимостей от executor)
                ------------------------------------------------------------------
                local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
                local mfl = math.floor
                local function b64_encode(data)
                    local out, n, k = {}, 0, 0
                    local len = #data
                    for i = 1, len, 3 do
                        local c1, c2, c3 = data:byte(i), data:byte(i + 1), data:byte(i + 2)
                        local word = c1 * 65536 + (c2 or 0) * 256 + (c3 or 0)
                        k = k + 4
                        out[k - 3] = B64:sub(mfl(word / 262144) % 64 + 1, mfl(word / 262144) % 64 + 1)
                        out[k - 2] = B64:sub(mfl(word / 4096) % 64 + 1, mfl(word / 4096) % 64 + 1)
                        if c2 then
                            out[k - 1] = B64:sub(mfl(word / 64) % 64 + 1, mfl(word / 64) % 64 + 1)
                        else
                            out[k - 1] = "="
                        end
                        if c3 then
                            out[k] = B64:sub(word % 64 + 1, word % 64 + 1)
                        else
                            out[k] = "="
                        end
                    end
                    return table.concat(out)
                end

                local function b64_decode(s)
                    local rev = {}
                    for i = 1, #B64 do rev[B64:sub(i, i)] = i - 1 end
                    s = s:gsub("[^%w%+%/=]", "")
                    local out = {}
                    for i = 1, #s, 4 do
                        local a, b, c, d = rev[s:sub(i, i)], rev[s:sub(i + 1, i + 1)],
                            rev[s:sub(i + 2, i + 2)], rev[s:sub(i + 3, i + 3)]
                        if a and b then
                            local word = a * 262144 + b * 4096 + (c or 0) * 64 + (d or 0)
                            out[#out + 1] = string.char(mfl(word / 65536) % 256)
                            if c then out[#out + 1] = string.char(mfl(word / 256) % 256) end
                            if d then out[#out + 1] = string.char(word % 256) end
                        end
                    end
                    return table.concat(out)
                end

                local function ui_notify(text, kind)
                    pcall(function()
                        Library:Notify({
                            Title    = "never.win",
                            Content  = tostring(text),
                            Duration = 3,
                            Type     = (kind == "Success" or kind == "Warning"
                                        or kind == "Error") and kind or nil,
                        })
                    end)
                end

                ------------------------------------------------------------------
                -- Безопасное создание виджета: если элемент не собрался,
                -- возвращаем заглушку с дефолтом — логика pena продолжает
                -- работать на дефолтных значениях, меню не падает целиком
                ------------------------------------------------------------------
                local function mkwidget(box, method, opts, defval, what)
                    if box then
                        local ok, h = pcall(box[method], box, opts)
                        if ok and type(h) == "table" then
                            return h
                        end
                        flog("FlowUI widget fail: " .. tostring(what)
                            .. " (" .. tostring(ok and "?" or h) .. ")")
                    end
                    return {
                        Get = function() return defval end,
                        Set = function() end,
                    }
                end

                local SECTION_ICONS = {
                    ["Anti-Aim"]        = "shield",
                    ["Jitter"]          = "wind",
                    ["Desync"]          = "shuffle",
                    ["Fake Lag"]        = "waves",
                    ["Defensive AA"]    = "shield-half",
                    ["Resolver"]        = "crosshair",
                    ["Performance"]     = "gauge",
                    ["Display"]         = "eye",
                    ["Hitsound"]        = "music",
                    ["Scenarios"]       = "footprints",
                    ["Exploits"]        = "zap",
                    ["Dodge AA"]        = "swords",
                    ["Peek AA"]         = "eye",
                    ["Rage Tweaks"]     = "target",
                    ["Effects"]         = "sparkles",
                    ["Enemy Teleports"] = "radar",
                    ["Config"]          = "settings",
                }

                ------------------------------------------------------------------
                -- Фасад секции: pena вызывает new_toggle/new_slider/...,
                -- внутри — реальные методы OuroFlow
                ------------------------------------------------------------------
                local function makeSection(name, side)
                    local box = nil
                    local okb, rbox = pcall(Tab.Groupbox, Tab, {
                        Name = name,
                        Icon = SECTION_ICONS[name],
                        Side = (side == "Right") and "Right" or "Left",
                    })
                    if okb and type(rbox) == "table" then
                        box = rbox
                    else
                        flog("FlowUI groupbox fail: " .. tostring(name)
                            .. " (" .. tostring(rbox) .. ")")
                    end

                    local sec = {}

                    function sec:new_toggle(name2, default)
                        local w = { _cb = nil }
                        local h = mkwidget(box, "Toggle", {
                            Name     = name2,
                            Default  = default == true,
                            Callback = function(v)
                                if w._cb then w._cb(v == true) end
                            end,
                        }, default == true, "toggle '" .. name2 .. "'")
                        function w:get() return h:Get() == true end
                        function w:set(v) pcall(h.Set, h, v == true) end
                        function w:set_callback(f) w._cb = f end
                        registry[name2] = {
                            get  = function() return h:Get() == true end,
                            set  = function(v) pcall(h.Set, h, v == true) end,
                            kind = "toggle",
                        }
                        reg_order[#reg_order + 1] = name2
                        return w
                    end

                    function sec:new_slider(name2, min, max, default, decimals, suffix)
                        local w = { _cb = nil }
                        local inc = 1
                        if decimals and decimals > 0 then inc = 10 ^ -decimals end
                        local d = tonumber(default) or min
                        if d < min then d = min elseif d > max then d = max end
                        local h = mkwidget(box, "Slider", {
                            Name     = name2,
                            Min      = min,
                            Max      = max,
                            Step     = inc,
                            Suffix   = suffix or "",
                            Default  = d,
                            Callback = function(v)
                                if w._cb then w._cb(tonumber(v) or d) end
                            end,
                        }, d, "slider '" .. name2 .. "'")
                        function w:get() return tonumber(h:Get()) or d end
                        function w:set(v) pcall(h.Set, h, tonumber(v) or min) end
                        function w:set_callback(f) w._cb = f end
                        registry[name2] = {
                            get  = function() return tonumber(h:Get()) or d end,
                            set  = function(v) pcall(h.Set, h, tonumber(v) or min) end,
                            kind = "slider",
                        }
                        reg_order[#reg_order + 1] = name2
                        return w
                    end

                    function sec:new_combobox(name2, options, default)
                        local w = { _cb = nil }
                        local function first(v)
                            if type(v) == "table" then return v[1] end
                            return v
                        end
                        local h = mkwidget(box, "Dropdown", {
                            Name     = name2,
                            Options  = options,
                            Default  = default,
                            Callback = function(v)
                                if w._cb then w._cb(first(v)) end
                            end,
                        }, default, "dropdown '" .. name2 .. "'")
                        function w:get() return first(h:Get()) end
                        function w:set(v) pcall(h.Set, h, v) end
                        function w:set_callback(f) w._cb = f end
                        registry[name2] = {
                            get  = function() return first(h:Get()) end,
                            set  = function(v) pcall(h.Set, h, v) end,
                            kind = "combo",
                        }
                        reg_order[#reg_order + 1] = name2
                        return w
                    end

                    function sec:new_keybind(name2, mode, key)
                        local w = { _cb = nil, _state = false }
                        local h = mkwidget(box, "Keybind", {
                            Name     = name2,
                            Default  = key,
                            Callback = function()
                                -- OuroFlow кидает колбек только на нажатие;
                                -- режим Hold добирается через InputEnded ниже
                                if mode == "Hold" then
                                    w._state = true
                                else
                                    w._state = not w._state
                                end
                                if w._cb then w._cb() end
                            end,
                        }, nil, "keybind '" .. name2 .. "'")
                        if mode == "Hold" then
                            pcall(function()
                                local UIS = game:GetService("UserInputService")
                                UIS.InputEnded:Connect(function(input, gp)
                                    if not gp and input.KeyCode ~= nil
                                       and h:Get() ~= nil
                                       and input.KeyCode == h:Get() then
                                        w._state = false
                                        if w._cb then w._cb() end
                                    end
                                end)
                            end)
                        end
                        function w:get() return w._state end
                        function w:set(v) w._state = v == true end
                        function w:set_callback(f) w._cb = f end
                        registry[name2] = {
                            get  = function() return w._state end,
                            set  = function(v) w._state = v == true end,
                            kind = "key",
                        }
                        reg_order[#reg_order + 1] = name2
                        return w
                    end

                    function sec:new_textbox(name2, placeholder, default)
                        local w = { _cb = nil }
                        local function as_str(v)
                            if type(v) == "table" then return tostring(v[1] or "") end
                            return tostring(v or "")
                        end
                        local h = mkwidget(box, "Input", {
                            Name        = name2,
                            Placeholder = placeholder or "",
                            Default     = default or "",
                            Callback    = function(v)
                                if w._cb then w._cb(as_str(v)) end
                            end,
                        }, default or "", "input '" .. name2 .. "'")
                        function w:get() return as_str(h:Get()) end
                        function w:set(v) pcall(h.Set, h, tostring(v or "")) end
                        function w:set_callback(f) w._cb = f end
                        registry[name2] = {
                            get  = function() return as_str(h:Get()) end,
                            set  = function(v) pcall(h.Set, h, tostring(v or "")) end,
                            kind = "text",
                        }
                        reg_order[#reg_order + 1] = name2
                        return w
                    end

                    function sec:new_button(name2, fn)
                        if box then
                            pcall(box.Button, box, { Name = name2, Callback = fn })
                        end
                        local b = {}
                        function b:click() pcall(fn) end
                        function b:get() return false end
                        function b:set() end
                        function b:set_callback() end
                        return b
                    end

                    return sec
                end

                ------------------------------------------------------------------
                -- Экспорт / импорт base64-конфига (вместо автозагрузки)
                -- Формат: "pena1" + строки "имя\tтип\tзначение"
                ------------------------------------------------------------------
                local function encode_config()
                    local parts = { "pena1" }
                    for i = 1, #reg_order do
                        local nm = reg_order[i]
                        local r  = registry[nm]
                        local ok, v = pcall(r.get)
                        if ok and v ~= nil then
                            parts[#parts + 1] = nm .. "\t" .. r.kind .. "\t" .. tostring(v)
                        end
                    end
                    return b64_encode(table.concat(parts, "\n"))
                end

                local function decode_config(b64)
                    local okData, data = pcall(b64_decode, tostring(b64 or ""))
                    if not okData or data:sub(1, 5) ~= "pena1" then
                        return nil, "не похоже на конфиг pena (битая строка?)"
                    end
                    local applied, skipped = 0, 0
                    for line in data:gmatch("[^\n]+") do
                        if line ~= "pena1" then
                            local nm, kind, val = line:match("^([^\t]+)\t([^\t]+)\t(.*)$")
                            local r = nm and registry[nm]
                            if r and val ~= nil then
                                local coerced
                                if r.kind == "toggle" or r.kind == "key" then
                                    coerced = (val == "true")
                                elseif r.kind == "slider" then
                                    coerced = tonumber(val)
                                else
                                    coerced = val
                                end
                                if coerced ~= nil and pcall(r.set, coerced) then
                                    applied = applied + 1
                                else
                                    skipped = skipped + 1
                                end
                            else
                                skipped = skipped + 1
                            end
                        end
                    end
                    return applied, skipped
                end

                -- Секция Config (правая колонка) — создаётся ДО установки
                -- фасада, чтобы провал здесь не оставил полудохлое меню
                local cfg_sec = makeSection("Config", "Right")
                local cfg_field = cfg_sec:new_textbox(
                    "Config string (base64)",
                    "вставь строку конфига и нажми Import",
                    ""
                )

                cfg_sec:new_button("Export config (base64)", function()
                    local str = encode_config()
                    cfg_field:set(str)
                    ui_notify("Конфиг закодирован (" .. #str .. " симв.), строка в поле выше", "Success")
                end)

                cfg_sec:new_button("Copy config string", function()
                    local raw = cfg_field:get()
                    if raw and raw ~= "" and gget("setclipboard") then
                        pcall(setclipboard, raw)
                        ui_notify("Строка конфига скопирована", "Success")
                    else
                        ui_notify("Поле пустое (сначала Export) или нет setclipboard", "Warning")
                    end
                end)

                cfg_sec:new_button("Import config", function()
                    local raw = cfg_field:get()
                    if not raw or raw == "" then
                        ui_notify("Поле конфига пустое", "Warning")
                        return
                    end
                    local applied, extra = decode_config(raw)
                    if applied == nil then
                        ui_notify("Import не удался: " .. tostring(extra), "Error")
                        return
                    end
                    ui_notify("Импортировано: " .. applied .. " значений, пропущено " .. tostring(extra), "Success")
                end)

                ------------------------------------------------------------------
                -- Фасад menu-API -> FlowUI: ставится ПОСЛЕДНИМ. Если хоть
                -- что-то выше упало, глобал menu не тронут и pena целиком
                -- остаётся на штатном меню чита.
                ------------------------------------------------------------------
                menu = setmetatable({
                    new_tab = function(_, name, icon)
                        local t = {}
                        function t:new_section(n, s)
                            return makeSection(n, s or "Left")
                        end
                        return t
                    end,
                }, {
                    __index = function(t, k)
                        t[k] = function(...) end
                        return t[k]
                    end,
                })

                -- уведомления: если у чита нет своего notify — используем FlowUI
                if gget("notify") == nil then
                    notify = function(title, text, dur)
                        ui_notify(text)
                    end
                end

                PENA_FLOWUI = {
                    Window   = Window,
                    Library  = Library,
                    Registry = registry,
                    Export   = encode_config,
                    Import   = decode_config,
                }
                flog("FlowUI ok: меню собрано (тема Gold, скрытие/показ — RightControl)")
            end)

            if not okW then
                flog("FlowUI off: сборка окна упала (" .. tostring(errW) .. ") — встроенное меню чита")
            end
        end
    end
end


-- PENA_FLOWUI ~= nil -> весь part1..4 строится во FlowUI
-- PENA_FLOWUI == nil -> штатное меню чита (fallback)

--[[
    ==========================================================================
    pena ULTIMATE v1.0  //  penablox RECODE  //  one-file HVH suite
    ==========================================================================
    Собрано из лучших частей:
      • sensii_aa.lua            -> база AA: at-target yaw, сценарии, флики,
                                    Breaker-джиттер, фейк-питч, индикаторы
      • aa_builder.lua           -> Defensive AA: триггеры, чоук 14t, tickbase
                                    shift, безопасный анчок на последнем тике
                                    (фикс фриза ротации на сервере)
      • ultimate_resolver_v12.lua-> ядро резолвера: pcall-защита, dirty-check
                                    plist.set, детерминированный анти-брут,
                                    детекторы (fake duck / spin / freestand /
                                    AA-off), бюджет фона, авто-троттлинг FPS
      • release 1.1.0.txt        -> Bayes-обучение углов (markov по хит/мисс),
                                    DT-aware AA, Fluctuate/Adaptive fake lag,
                                    Skitter/джиттер-режимы, Asymmetric desync,
                                    Cut-lag-while-shooting
      • messa5ge.txt (unsyk)     -> ЭКСПЛОЙТЫ: No-spread режим, DT peek,
                                    On-shot AA, Peek AA (hold/flip/randomize),
                                    Dodge AA (реролл+свинги+тик-шифт), Rage
                                    tweaks (условный хитчанс), level pitch,
                                    Delayed inverter, детектор телепортов
                                    врагов, килл/хит эффекты (render3d)
      • AntiResolver 2.0         -> Roll/Extended angles (Static/Follow/
                                    Opposite Inverter/Jitter/Sway + enabled
                                    API), override_fake_pitch_angle, сценарии
                                    Crouch moving / Air crouch / Slow walk,
                                    гистерезис состояний (state delay)
      • killfeed_nick_animation  -> анимированный клантег в килфиде
      • messag1e.txt             -> хитсаунд-оверрайд (починен volume)

    ОПТИМИЗАЦИЯ (анти-лаг):
      - весь конфиг кешируется в таблицу C, пересборка 1 раз в 0.5с
      - все внешние вызовы под pcall, nil в оверрайды не передаётся
      - plist.set только при изменении значения (dirty-check)
      - ближайший враг пересчитывается 16 Hz, не каждый тик
      - резолвер: фокус 32 Hz + round-robin фон с бюджетом, авто-троттлинг
        при frametime > 22ms
      - никаких workspace:Raycast в тике (peek-триггеры убраны сознательно)
      - HUD на render.indicator (zero-allocation пул), без Drawing.new каждый
        кадр
    ==========================================================================
]]

----------------------------------------------------------------
-- 0. Локализация глобалов + утилиты
----------------------------------------------------------------
local m_floor, m_abs, m_ceil = math.floor, math.abs, math.ceil
local m_min, m_max   = math.min, math.max
local m_random       = math.random
local m_deg, m_rad   = math.deg, math.rad
local m_atan2        = math.atan2 or math.atan
local m_cos, m_sin   = math.cos, math.sin
local m_sqrt         = math.sqrt
local s_format       = string.format
local s_lower        = string.lower
local s_find         = string.find
local t_concat       = table.concat
local pcall, type, tostring, tonumber = pcall, type, tostring, tonumber

local DEG = "\194\176" -- °

local now_fn = os.clock
if globals and globals.realtime then now_fn = globals.realtime end

local TICK = 0.015625
if globals and globals.tickinterval then
    local ok, v = pcall(globals.tickinterval)
    if ok and type(v) == "number" and v > 0 then TICK = v end
end

local function wrap180(a)
    a = a % 360
    if a >  180 then a = a - 360 end
    if a < -180 then a = a + 360 end
    return a
end

local function ang_diff(a, b)
    return m_abs(wrap180(a - b))
end

local function pick(t)
    return t[m_random(1, #t)]
end

-- Vector3-безопасное чтение осей: у Roblox-Vector3 есть только .X/.Y/.Z
-- (lowercase .x/.y/.z кидает ошибку), у plain-таблиц наоборот есть только
-- lowercase. Сначала пробуем .X — для обычных таблиц это nil, и тогда
-- читается .x. nil -> 0.
v3x = function(v)
    if v == nil then return 0 end
    local a = v.X
    if a ~= nil then return a end
    return v.x or 0
end

v3y = function(v)
    if v == nil then return 0 end
    local a = v.Y
    if a ~= nil then return a end
    return v.y or 0
end

v3z = function(v)
    if v == nil then return 0 end
    local a = v.Z
    if a ~= nil then return a end
    return v.z or 0
end

local function send_notify(title, text, dur)
    pcall(notify, title, text, dur or 2, false)
end

----------------------------------------------------------------
-- 1. Меню
----------------------------------------------------------------
local tab = menu.new_tab("never.win", "rbxassetid://10734975692")

local sec_aa   = tab:new_section("Anti-Aim",      "Left")
local sec_jit  = tab:new_section("Jitter",        "Left")
local sec_ds   = tab:new_section("Desync",        "Left")
local sec_lag  = tab:new_section("Fake Lag",      "Left")
local sec_def  = tab:new_section("Defensive AA",  "Left")
local sec_rs   = tab:new_section("Resolver",      "Left")
local sec_perf = tab:new_section("Performance",   "Right")
local sec_disp = tab:new_section("Display",       "Right")
local sec_hs   = tab:new_section("Hitsound",      "Right")

-- кеш конфига: читаем элемент только на изменении / раз в 0.5с
local C, binds = {}, {}
local function reg(k, h)
    C[k] = h:get()
    binds[#binds + 1] = { k, h }
    h:set_callback(function() C[k] = h:get() end)
    return h
end

----------------------------------------------------------------
-- Anti-Aim
----------------------------------------------------------------
reg("aa_on",       sec_aa:new_toggle ("Enable pena AA", true))
reg("base_mode",   sec_aa:new_combobox("Base yaw", { "At target", "Backwards", "Freestand" }, "At target"))
reg("pitch_sel",   sec_aa:new_combobox("Pitch", { "Down", "Up", "Zero", "Alternate", "Random" }, "Down"))
reg("auto_inv",    sec_aa:new_slider ("Auto-invert ~every", 0, 16, 5, 0, "t"))
local m_left   = sec_aa:new_keybind("Manual LEFT",  "Toggle", "X")
local m_right  = sec_aa:new_keybind("Manual RIGHT", "Toggle", "C")
local m_invert = sec_aa:new_keybind("Invert desync", "Toggle", "F")

----------------------------------------------------------------
-- Jitter
----------------------------------------------------------------
reg("jit_mode",   sec_jit:new_combobox("Mode",
    { "Off", "Breaker", "Skitter", "Sway", "Random", "3-Way", "Step-Hold" }, "Breaker"))
reg("jit_range",  sec_jit:new_slider("Range", 5, 90, 45, 0, DEG))
reg("jit_period", sec_jit:new_slider("Period (Sway/Step-Hold)", 2, 64, 12, 0, "t"))
reg("fp_on",      sec_jit:new_toggle("Fake pitch", true))
reg("fp_range",   sec_jit:new_slider("Fake pitch range", 5, 40, 20, 0, DEG))
reg("flick_on",   sec_jit:new_toggle("Pitch flicks", true))
reg("flick_ch",   sec_jit:new_slider("Flick chance", 1, 100, 20, 0, "%"))
reg("flick_min",  sec_jit:new_slider("Min flick ticks", 2, 16, 4, 0, "t"))
reg("flick_max",  sec_jit:new_slider("Max flick ticks", 4, 32, 10, 0, "t"))
reg("flick_shot", sec_jit:new_toggle("Flick on own shot", true))

----------------------------------------------------------------
-- Desync
----------------------------------------------------------------
reg("ds_on",      sec_ds:new_toggle("Enable desync", true))
reg("ds_mode",    sec_ds:new_combobox("Mode", { "Static", "Jitter", "Delayed", "Asymmetric", "Fake forward" }, "Jitter"))
reg("ds_amount",  sec_ds:new_slider("Amount", 0, 86, 86, 0, DEG))
reg("ds_switch",  sec_ds:new_slider("Side switch interval", 2, 32, 8, 0, "t"))
reg("roll_mode",  sec_ds:new_combobox("Roll mode",
    { "Off", "Static", "Follow Inverter", "Opposite Inverter", "Jitter", "Sway" }, "Off"))
reg("roll_amt",   sec_ds:new_slider("Roll amount", 0, 100, 85, 0, "%"))
reg("roll_per",   sec_ds:new_slider("Roll period", 1, 32, 4, 0, "t"))

----------------------------------------------------------------
-- Scenarios (приоритет: Bhop > In Air > Crouch)
----------------------------------------------------------------
local sec_scn = tab:new_section("Scenarios", "Left")
reg("air_en",     sec_scn:new_toggle("In Air scenario", true))
reg("air_pitch",  sec_scn:new_combobox("In Air pitch", { "Default", "Down", "Up", "Zero", "Random" }, "Up"))
reg("air_ds",     sec_scn:new_slider("In Air desync", 0, 86, 58, 0, DEG))
reg("bhop_en",    sec_scn:new_toggle("Bhop scenario", true))
reg("bhop_pitch", sec_scn:new_combobox("Bhop pitch", { "Default", "Down", "Up", "Zero", "Random" }, "Zero"))
reg("bhop_ds",    sec_scn:new_slider("Bhop desync", 0, 86, 40, 0, DEG))
reg("bhop_speed", sec_scn:new_slider("Bhop min speed", 5, 100, 25, 0, "st/s"))
reg("cr_en",      sec_scn:new_toggle("Crouch scenario", true))
reg("cr_pitch",   sec_scn:new_combobox("Crouch pitch", { "Default", "Down", "Up", "Zero", "Random" }, "Down"))
reg("cr_ds",      sec_scn:new_slider("Crouch desync", 0, 86, 86, 0, DEG))
-- AntiResolver 2.0: тонкие состояния + гистерезис
reg("crmv_en",    sec_scn:new_toggle("Crouch moving scenario", true))
reg("crmv_pitch", sec_scn:new_combobox("Crouch move pitch", { "Default", "Down", "Up", "Zero", "Random" }, "Down"))
reg("crmv_ds",    sec_scn:new_slider("Crouch move desync", 0, 86, 70, 0, DEG))
reg("aircr_en",   sec_scn:new_toggle("Air crouch scenario", true))
reg("aircr_pitch", sec_scn:new_combobox("Air crouch pitch", { "Default", "Down", "Up", "Zero", "Random" }, "Up"))
reg("aircr_ds",   sec_scn:new_slider("Air crouch desync", 0, 86, 58, 0, DEG))
reg("slow_en",    sec_scn:new_toggle("Slow walk scenario", false))
reg("slow_pitch", sec_scn:new_combobox("Slow pitch", { "Default", "Down", "Up", "Zero", "Random" }, "Default"))
reg("slow_ds",    sec_scn:new_slider("Slow desync", 0, 86, 86, 0, DEG))
reg("slow_thr",   sec_scn:new_slider("Slow speed threshold", 0, 30, 8, 0, "st/s"))
reg("state_delay", sec_scn:new_slider("State delay (hysteresis)", 1, 12, 3, 0, "t"))

----------------------------------------------------------------
-- Fake Lag (release 1.1.0: Fluctuate/Adaptive + DT-aware)
----------------------------------------------------------------
reg("lag_on",     sec_lag:new_toggle("Enable fake lag", true))
reg("lag_mode",   sec_lag:new_combobox("Mode", { "Static", "Random", "Fluctuate", "Adaptive" }, "Fluctuate"))
reg("lag_max",    sec_lag:new_slider("Max choke", 1, 14, 12, 0, "t"))
reg("lag_min",    sec_lag:new_slider("Min choke", 0, 14, 4, 0, "t"))
reg("lag_var",    sec_lag:new_slider("Variability", 0, 100, 35, 0, "%"))
reg("dt_aware",   sec_lag:new_toggle("DT-aware AA (cap lag)", true))
reg("dt_lag",     sec_lag:new_slider("Max lag with DT", 0, 6, 1, 0, "t"))
reg("dt_nolag",   sec_lag:new_toggle("No lag when DT charged + target", true))
reg("shoot_cut",  sec_lag:new_toggle("Cut lag while shooting", true))

----------------------------------------------------------------
-- Defensive AA (aa_builder + release flick styles)
----------------------------------------------------------------
reg("def_on",      sec_def:new_toggle("Enable Defensive AA", false))
reg("def_trig_fire", sec_def:new_toggle("Trigger: on shot", true))
reg("def_trig_air",  sec_def:new_toggle("Trigger: in-air cycle", false))
reg("def_trig_periodic", sec_def:new_toggle("Trigger: periodic", false))
reg("def_dur",     sec_def:new_slider("Burst duration", 1, 14, 5, 0, "t"))
reg("def_interval", sec_def:new_slider("Cooldown", 4, 64, 16, 0, "t"))
reg("def_style",   sec_def:new_combobox("Flick style", { "Yaw only", "Yaw+Pitch", "Pitch only", "Full random" }, "Yaw+Pitch"))
reg("def_yaw",     sec_def:new_combobox("Defensive yaw", { "Flick", "Random", "Spin" }, "Flick"))
reg("def_pitch",   sec_def:new_combobox("Defensive pitch", { "Flip", "Up", "Random" }, "Flip"))
reg("def_choke",   sec_def:new_toggle("Force max choke (14t)", true))
reg("def_shift",   sec_def:new_toggle("Tickbase shift (break LC)", true))
reg("def_shift_amt", sec_def:new_slider("Shift ticks", 1, 14, 14, 0, "t"))
reg("def_notify",  sec_def:new_toggle("Notify on trigger", false))

----------------------------------------------------------------
-- Resolver (ultimate_resolver v12 + Bayes из release 1.1.0)
----------------------------------------------------------------
reg("rs_on",          sec_rs:new_toggle("Enable Lua resolver", true))
reg("rs_baim_at",     sec_rs:new_slider("BAim after misses", 1, 5, 2, 0, "m"))reg("rs_baim_wait",   sec_rs:new_slider("BAim delay", 0, 1000, 150, 0, "ms"))
reg("rs_hold",        sec_rs:new_slider("Hold angle on shot", 0, 10, 3, 0, "t"))
reg("rs_min_dmg",     sec_rs:new_slider("Min damage", 1, 100, 20, 0, "dmg"))
reg("rs_dyn_dmg",     sec_rs:new_toggle("Dynamic min damage (lethal)", false))
reg("rs_decay",       sec_rs:new_slider("Miss decay", 1, 10, 3, 0, "s"))
reg("rs_fd",          sec_rs:new_toggle("Fake duck detection", true))
reg("rs_free",        sec_rs:new_toggle("Freestanding detection", true))
reg("rs_anti_brute",  sec_rs:new_toggle("Smart cycle (skip missed)", true))
reg("rs_jitter",      sec_rs:new_toggle("Defeat random jitter", true))
reg("rs_bayes",       sec_rs:new_toggle("Bayes learning (hit/miss)", true))
reg("rs_aaoff",       sec_rs:new_toggle("AA-off detection", true))
reg("rs_track_move",  sec_rs:new_toggle("Track enemy movement", true))
reg("rs_track_air",   sec_rs:new_toggle("Track enemy in-air", true))
reg("rs_anim",        sec_rs:new_toggle("Use animstate", true))
reg("rs_move_pause",  sec_rs:new_toggle("Pause while moving/jumping", false))
reg("rs_replace",     sec_rs:new_toggle("Disable built-in resolver", false))

reg("rs_budget",      sec_perf:new_slider("BG targets / tick", 0, 4, 1, 0, ""))
reg("rs_throttle",    sec_perf:new_toggle("Auto throttle (low FPS)", true))

reg("ind_on",         sec_disp:new_toggle("AA indicators", true))
reg("ind_target",     sec_disp:new_toggle("Show nearest target", true))
reg("rs_hud",         sec_disp:new_toggle("Resolver indicator", true))
reg("rs_point",       sec_disp:new_toggle("Draw aim point", true))
reg("rs_debug",       sec_disp:new_toggle("Console debug", false))
sec_disp:new_button("RESET (panic)", function()
    pcall(plist.reset_all)
    pcall(rage.reset)
    pcall(aa.reset)
    if xp_reset then pcall(xp_reset) end
    states, focus_player, focus_state = {}, nil, nil
    applied_min, applied_hc = -1, -1
    send_notify("never.win", "Panic reset done", 1.5)
end)

----------------------------------------------------------------
-- Exploits & extras (unsyk: peek/dodge/on-shot, no-spread, DT peek)
----------------------------------------------------------------

local S = {} -- секции exploits-блока: S.x, S.dg, S.px, S.rg, S.fx, S.tp (экономия локалок)
S.x  = tab:new_section("Exploits",        "Right")
S.dg = tab:new_section("Dodge AA",        "Right")
S.px = tab:new_section("Peek AA",         "Right")
S.rg = tab:new_section("Rage Tweaks",     "Right")
S.fx = tab:new_section("Effects",         "Right")
S.tp = tab:new_section("Enemy Teleports", "Right")

-- хуки из part4 объявлены глобалами: panic-кнопка выше по файлу должна их видеть
xp_tick         = nil  -- (tick, now) -> true   : dodge AA заменил обычный AA
xp_after_desync = nil  -- (tick, now)            : peek / on-shot поверх обычного AA
xp_exploit      = nil  -- (now) -> hc?, md?      : no-spread / DT peek (высший приоритет)
xp_rage         = nil  -- (now) -> hc?, md?      : rage tweaks
xp_reset        = nil  -- ()                     : сброс эксплойтов (panic)

reg("ns_on",    S.x:new_toggle("No-spread mode", false))
local ns_key    = S.x:new_keybind("NS toggle key", "Toggle", "N")
reg("ns_hc",    S.x:new_slider("NS hitchance", 0, 100, 1, 0, "%"))
reg("ns_md",    S.x:new_slider("NS min damage (0 = lethal)", 0, 100, 0, 0, "hp"))
reg("ns_half",  S.x:new_toggle("NS: half hp with DT weapon", true))
reg("ns_ba",    S.x:new_toggle("NS: no baim after misses", true))
reg("dtp_on",   S.x:new_toggle("DT peek", false))
local dtp_key   = S.x:new_keybind("DT peek key", "Hold", "LeftAlt")
reg("dtp_dmg",  S.x:new_slider("DT peek damage (0 = half hp)", 0, 100, 0, 0, "hp"))
reg("dtp_hc",   S.x:new_slider("DT peek hitchance", 0, 100, 35, 0, "%"))
reg("os_on",    S.x:new_toggle("On-shot AA", false))
reg("os_mode",  S.x:new_combobox("On-shot mode",
    { "Flip desync", "Max desync flip", "Flip + yaw 180", "Hide head" }, "Max desync flip"))
reg("os_len",   S.x:new_slider("On-shot duration", 1, 8, 4, 0, "t"))
reg("os_unch",  S.x:new_toggle("Unchoke on shot", true))
reg("up_fix",   S.x:new_toggle("Level pitch vs high target", true))

reg("dg_mode",  S.dg:new_combobox("Dodge AA", { "Off", "On threat", "Always" }, "Off"))
reg("dg_rate",  S.dg:new_slider("Reroll every", 20, 250, 50, 0, "ms"))
reg("dg_min",   S.dg:new_slider("Min desync", 10, 86, 30, 0, DEG))
reg("dg_max",   S.dg:new_slider("Max desync", 20, 86, 86, 0, DEG))
reg("dg_asym",  S.dg:new_toggle("Asymmetric", true))
reg("dg_yaw",   S.dg:new_slider("Random yaw", 0, 45, 30, 0, DEG))
reg("dg_pitch", S.dg:new_toggle("Pitch scramble", false))
reg("dg_swing", S.dg:new_slider("Swing every (0 off)", 0, 2000, 400, 0, "ms"))
reg("dg_shift", S.dg:new_slider("Swing shift ticks", 0, 14, 0, 0, "t"))
reg("dg_range", S.dg:new_slider("Threat range", 20, 500, 300, 0, "st"))
reg("dg_hit",   S.dg:new_toggle("Re-roll when hit", true))

reg("px_mode",  S.px:new_combobox("Peek AA",
    { "Off", "Hold side", "Flip then hold", "Max desync hold", "Randomize" }, "Off"))
reg("px_len",   S.px:new_slider("Peek window", 4, 64, 24, 0, "t"))

reg("rg_air",   S.rg:new_slider("Hitchance in air", 0, 100, 0, 0, "%"))
reg("rg_ns",    S.rg:new_slider("Hitchance unscoped", 0, 100, 0, 0, "%"))
reg("rg_dk",    S.rg:new_slider("Hitchance vs crouched", 0, 100, 0, 0, "%"))
reg("rg_mv",    S.rg:new_slider("Hitchance moving", 0, 100, 0, 0, "%"))
reg("rg_le",    S.rg:new_toggle("Lethal min damage", false))

local SND_LIST = { "Off", "skeet", "neverlose", "fatality", "bell", "bubble", "pop", "ding",
    "sparkle", "laser", "bip", "punch", "crack", "bite", "bonk", "arcade", "metallic",
    "zap", "click", "coin", "glass", "retro", "hit" }
reg("fx_kill",  S.fx:new_combobox("Kill effect", { "Off", "Shockwave", "Ascend", "Pillar" }, "Shockwave"))
reg("fx_hit",   S.fx:new_combobox("Hit effect", { "Off", "Ring", "Spark" }, "Off"))
reg("fx_snd",   S.fx:new_combobox("Hit sound", SND_LIST, "Off"))
reg("fx_ksnd",  S.fx:new_combobox("Kill sound", SND_LIST, "Off"))
reg("fx_vol",   S.fx:new_slider("FX volume", 0, 100, 70, 0, "%"))

reg("tp_on",  S.tp:new_toggle("Detect enemy teleports", true))
reg("tp_run", S.tp:new_slider("Run speed", 10, 80, 30, 0, "st/s"))
reg("tp_min", S.tp:new_slider("Min jump", 1, 10, 2.5, 1, "st"))
reg("tp_say", S.tp:new_toggle("Console line per teleport", false))

----------------------------------------------------------------
-- Killfeed tag: always on, text "never,win", random animation mode
-- and random frame time (Static/Typewriter excluded). Виджеты меню
-- убраны, логика живёт в part3.
----------------------------------------------------------------

----------------------------------------------------------------
-- Hitsound (messag1e.txt, починено)
----------------------------------------------------------------
reg("hs_on",  sec_hs:new_toggle("Override hitsound", false))
reg("hs_vol", sec_hs:new_slider("Volume", 0, 200, 100, 0, "%"))
reg("hs_pitch", sec_hs:new_slider("Pitch", 50, 200, 100, 0, "%"))

local hs_names
do
    local ok, list = pcall(sounds.get_hitsound_names)
    if ok and type(list) == "table" and #list > 0 then
        hs_names = list
    else
        hs_names = { "skeet", "neverlose", "bell", "bubble", "fatality", "laser", "coin", "glass" }
    end
end
reg("hs_name", sec_hs:new_combobox("Preset", hs_names, "skeet"))
local hs_id_box = sec_hs:new_textbox("Custom asset ID", "rbxassetid://...", "")

local next_cfg = 0
local function refresh_cfg()
    for i = 1, #binds do
        local b = binds[i]
        C[b[1]] = b[2]:get()
    end
end

-- объявляется ПОСЛЕ C, чтобы замыкание видело кеш конфига
local function dbg(msg)
    if C.rs_debug then pcall(client.log, "[pena] " .. msg) end
end

-- частые keybinds читаем напрямую (дешево, но не в кеше)
local function kb(h) return h and h:get() or false end

-- ================================================================
-- 2. AA-ДВИЖОК  (sensii_aa + release 1.1.0 + aa_builder defensive)
-- ================================================================

-- runtime state AA
local manual_dir, last_manual = nil, nil
local ds_side = false            -- false = fake left / real right
ds_side_global = false           -- снапшот для part4 (on-shot / peek)
local ds_timer = 0
local auto_flip = false
local next_flip = 0
local pitch_value = -89
local pitch_timer = 0
local pitch_flip = false
local fp_value, fp_timer = 0, 0
local fp_was_on = false          -- был ли активен fake pitch (для release angle)
local roll_was_on = false        -- был ли активен roll (для release enabled)
local scen_hold, scen_next_want, scen_next_n = nil, nil, 0  -- гистерезис сценариев
local jit_random, jit_timer = 0, 0
local skitter_val = 0
local flick_ticks, flick_up = 0, false
local dirty = false
local target_name, target_dist = nil, nil
local base_name_out = "BACKWARDS"
local scen_out, scen_ds_out = nil, nil

-- lag runtime
local lag_flip, lag_prev_choking = false, false

-- defensive runtime
local def_active, def_ticks_left = false, 0
local def_last_trigger = -999

-- ближайший враг: кеш 16 Hz (не каждый тик -> меньше мусора)
local near_e, near_pos, near_lpos = nil, nil, nil
local near_next = 0
local lp_self, lp_self_next = nil, 0    -- кеш локального игрока для level pitch

local function get_lp_self(now)
    if lp_self and now < lp_self_next then return lp_self end
    lp_self_next = now + 1.0
    local ok, p2 = pcall(entity.get_local_player)
    if ok then lp_self = p2 end
    return lp_self
end

local function nearest_enemy(now)
    if now < near_next then return near_e, near_pos, near_lpos end
    near_next = now + TICK * 4

    local ok, lp = pcall(entity.get_local_player)
    near_e, near_pos, near_lpos = nil, nil, nil
    if not ok or not lp then return nil, nil, nil end

    local okp, lpos = pcall(entity.get_player_position, lp)
    if not okp or not lpos then return nil, nil, nil end
    near_lpos = lpos

    local okn, list = pcall(entity.get_enemies)
    if not okn or not list then return nil, nil, nil end

    local best, best_pos, best_d = nil, nil, math.huge
    for i = 1, #list do
        local e = list[i]
        local alive = false
        if e then
            local oka, a = pcall(entity.is_alive, e)
            alive = oka and a or false
        end
        if alive then
            local okp2, p = pcall(entity.get_player_position, e)
            if okp2 and p then
                local d = (p - lpos).Magnitude
                if d < best_d then best, best_pos, best_d = e, p, d end
            end
        end
    end
    near_e, near_pos = best, best_pos
    return near_e, near_pos, near_lpos
end

-- мировой янк из from в to (Roblox: forward = -Z)
local function yaw_towards(from, to)
    local d = to - from
    return wrap180(m_deg(m_atan2(-d.X, -d.Z)))
end

local PITCHES = { -89, 89, 0, 55, -55 }

local function pitch_from_mode(m, tick)
    if m == "Down" then return -89
    elseif m == "Up" then return 89
    elseif m == "Zero" then return 0
    elseif m == "Alternate" then
        return (tick % 2 == 0) and 89 or -89
    elseif m == "Random" then return m_random(-89, 89)
    end
    return -89
end

-- jitter: возвращает оффсет в градусах
local function jitter_value(mode, jr, tick)
    if mode == "Sway" then
        return m_sin(tick * 0.18) * jr
    elseif mode == "Random" then
        jit_timer = jit_timer + 1
        if jit_timer >= 4 then
            jit_timer = 0
            jit_random = (m_random() < 0.5 and -1 or 1) * m_random(5, jr)
        end
        return jit_random
    elseif mode == "3-Way" then
        local step = m_floor(tick / 4) % 3
        if step == 0 then return 0 end
        if step == 1 then return jr end
        return -jr
    elseif mode == "Step-Hold" then
        local p = m_max(2, C.jit_period or 12)
        jit_timer = jit_timer + 1
        if jit_timer >= p then
            jit_timer = 0
            jit_random = (m_random() < 0.5 and -1 or 1) * m_random(jr * 0.5, jr)
        end
        return jit_random
    elseif mode == "Skitter" then
        -- random-walk в пределах диапазона (release 1.1.0)
        local step = jr * 0.45
        skitter_val = skitter_val + (m_random() * 2 - 1) * step
        if skitter_val >  jr then skitter_val =  jr end
        if skitter_val < -jr then skitter_val = -jr end
        return skitter_val
    elseif mode == "Breaker" then
        -- анти-брутфорс: каждые 2 тика широкий рандомный угол
        jit_timer = jit_timer + 1
        if jit_timer >= 2 then
            jit_timer = 0
            jit_random = pick({ -jr, -jr * 0.5, jr * 0.5, jr })
            if m_random() < 0.35 then
                jit_random = jit_random + (m_random() < 0.5 and -1 or 1) * m_random(10, 25)
            end
        end
        return jit_random
    end
    return 0
end

-- Defensive AA: применение бёрста (aa_builder apply_defensive_aa)
local function apply_defensive(tick)
    local style = C.def_style or "Yaw+Pitch"
    local do_yaw, do_pitch = false, false
    if style == "Yaw only" then
        do_yaw = true
    elseif style == "Pitch only" then
        do_pitch = true
    elseif style == "Full random" then
        do_yaw, do_pitch = true, true
    else
        do_yaw, do_pitch = true, true
    end

    if do_pitch then
        local p = C.def_pitch or "Flip"
        if p == "Up" then
            aa.override_pitch(89)
        elseif p == "Random" then
            aa.override_pitch(m_random(-89, 89))
        else -- Flip
            aa.override_pitch((tick % 2 == 0) and 89 or -89)
        end
    end

    if do_yaw then
        local y = C.def_yaw or "Flick"
        if y == "Random" then
            aa.override_yaw(m_random(-180, 180), "camera")
        elseif y == "Spin" then
            aa.override_yaw((tick * 28) % 360 - 180, "camera")
        else -- Flick: >120° за кадр ломает вражеский резолвер
            aa.override_yaw((tick % 2 == 0) and 180 or -180, "camera")
        end
    end

    aa.override_body_yaw(true)
    aa.override_desync_limits(86, 86)
    aa.override_inverter(tick % 2 == 0)

    -- финальный тик: безопасный анчок — даём движку отправить пакеты,
    -- чтобы ротация на сервере не замерзла (баг из aa_builder)
    if def_ticks_left <= 1 then
        if C.def_choke then
            aa.override_fake_lag_limit(0)
            aa.override_fake_lag(false)
        end
    elseif C.def_choke then
        aa.override_fake_lag(true)
        aa.override_fake_lag_limit(14)
    end
end

local function trigger_defensive(tick, reason)
    if not C.def_on or def_active then return false end
    if tick - def_last_trigger < (C.def_interval or 16) then return false end

    def_active = true
    def_ticks_left = C.def_dur or 5
    def_last_trigger = tick

    -- tickbase shift (spends DT) — рвёт симуляцию под pcall
    if C.def_shift then
        pcall(function()
            local amt = C.def_shift_amt or 14
            if rage.force_shift then rage.force_shift(amt)
            elseif rage.shift_ticks then rage.shift_ticks(amt) end
        end)
    end

    if C.def_notify then
        send_notify("Defensive AA", "Triggered: " .. tostring(reason or "?"), 1.5)
    end
    dbg("DEF triggered: " .. tostring(reason))
    return true
end

-- основной AA-тик
local function aa_tick(tick, now)
    if not C.aa_on then
        if dirty then
            pcall(aa.reset)
            dirty = false
        end
        target_name, target_dist = nil, nil
        scen_out, scen_ds_out = nil, nil
        return
    end
    dirty = true

    -- defensive burst: перекрывает обычный AA
    if def_active then
        def_ticks_left = def_ticks_left - 1
        apply_defensive(tick)
        if def_ticks_left <= 0 then
            def_active = false
            pcall(aa.override_fake_lag, C.lag_on and true or false)
            pcall(aa.override_fake_lag_limit, C.lag_max or 12)
        end
        return
    end

    ---------------------------------------------------------- manual
    local L, R = kb(m_left), kb(m_right)
    if L and not R then
        manual_dir = "Left"
    elseif R and not L then
        manual_dir = "Right"
    else
        manual_dir = nil
    end
    if manual_dir ~= last_manual then
        last_manual = manual_dir
        if manual_dir then
            send_notify("pena AA", "Manual: " .. manual_dir, 1.2)
        end
    end

    -------------------------------------------------------- base yaw
    local base_yaw, base_name = 180, "BACKWARDS"
    local mode = C.base_mode

    if mode == "At target" or mode == "Freestand" then
        local e, epos, lpos = nearest_enemy(now)
        if e and epos and lpos then
            local ty = yaw_towards(lpos, epos)
            target_dist = (epos - lpos).Magnitude
            local oki, info = pcall(entity.get_info, e)
            target_name = (oki and info and info.name) or nil

            if mode == "At target" then
                base_yaw = ty                -- резолверы, ждущие backwards, летят мимо
                base_name = "AT TARGET"
            else
                local off = (ds_side and 35 or -35)
                base_yaw = wrap180(ty + 180 + off)
                base_name = "FREESTAND"
            end
        else
            target_name, target_dist = nil, nil
        end
    else
        target_name, target_dist = nil, nil
    end

    aa.override_yaw(base_yaw, "world")

    local static_off = 0
    if manual_dir == "Left"  then static_off = 90 end
    if manual_dir == "Right" then static_off = -90 end
    aa.override_yaw_offset(static_off)

    ----------------------------------------------------- pitch flicks
    if flick_ticks > 0 then
        flick_ticks = flick_ticks - 1
    elseif C.flick_on then
        if m_random() < ((C.flick_ch or 20) / 2000) then
            local tmin, tmax = C.flick_min or 4, C.flick_max or 10
            if tmin > tmax then tmin, tmax = tmax, tmin end
            flick_ticks = m_random(tmin, tmax)
            flick_up = m_random() < 0.5
        end
    end

    -------------------------------------------------------- scenarios
    -- AntiResolver 2.0: 6 состояний + гистерезис (state delay) --
    scen_out = nil
    local scen_pitch, scen_ds = nil, nil
    local grounded = false
    do
        local okg, g = pcall(movement.is_grounded)
        grounded = okg and g or false
    end
    local spd = 0
    do
        local oks, s2 = pcall(movement.get_speed)
        spd = oks and s2 or 0
    end
    local duck = 0
    do
        local okd, d2 = pcall(movement.get_duck_amount)
        duck = okd and d2 or 0
    end

    -- мгновенный кандидат по приоритету: AirCrouch > Bhop > Air > CrouchMove > Crouch > Slow
    local want, w_pitch, w_ds = nil, nil, nil
    if not grounded then
        if duck > 0.5 and C.aircr_en then
            want, w_pitch, w_ds = "AIRCR", C.aircr_pitch, C.aircr_ds
        elseif C.bhop_en and spd >= (C.bhop_speed or 25) then
            want, w_pitch, w_ds = "BHOP", C.bhop_pitch, C.bhop_ds
        elseif C.air_en then
            want, w_pitch, w_ds = "AIR", C.air_pitch, C.air_ds
        end
    else
        local thr = C.slow_thr or 8
        if duck > 0.5 then
            if spd > thr and C.crmv_en then
                want, w_pitch, w_ds = "CRMOVE", C.crmv_pitch, C.crmv_ds
            elseif C.cr_en then
                want, w_pitch, w_ds = "CROUCH", C.cr_pitch, C.cr_ds
            end
        elseif C.slow_en and spd < thr and spd > 0.5 then
            want, w_pitch, w_ds = "SLOW", C.slow_pitch, C.slow_ds
        end
    end

    -- гистерезис: сценарий меняется только после state_delay тиков
    -- стабильного кандидата (против дребезга AIR <-> CROUCH на frame-perfect)
    if want ~= scen_hold then
        if want == scen_next_want then
            scen_next_n = scen_next_n + 1
        else
            scen_next_want, scen_next_n = want, 1
        end
        if scen_next_n >= (C.state_delay or 3) or want == nil or scen_hold == nil then
            scen_hold = want
            scen_next_want, scen_next_n = nil, 0
        end
    else
        scen_next_want, scen_next_n = nil, 0
    end

    if scen_hold == "BHOP" then
        scen_out, scen_pitch, scen_ds = "BHOP", C.bhop_pitch, C.bhop_ds
    elseif scen_hold == "AIR" then
        scen_out, scen_pitch, scen_ds = "AIR", C.air_pitch, C.air_ds
    elseif scen_hold == "AIRCR" then
        scen_out, scen_pitch, scen_ds = "AIRCR", C.aircr_pitch, C.aircr_ds
    elseif scen_hold == "CROUCH" then
        scen_out, scen_pitch, scen_ds = "CROUCH", C.cr_pitch, C.cr_ds
    elseif scen_hold == "CRMOVE" then
        scen_out, scen_pitch, scen_ds = "CRMOVE", C.crmv_pitch, C.crmv_ds
    elseif scen_hold == "SLOW" then
        scen_out, scen_pitch, scen_ds = "SLOW", C.slow_pitch, C.slow_ds
    end

    -- in-air cycle триггер defensive
    if C.def_trig_air and not grounded and C.def_on then
        trigger_defensive(tick, "In-Air Cycle")
    end
    -- периодический триггер
    if C.def_trig_periodic and C.def_on then
        trigger_defensive(tick, "Periodic")
    end

    local now2 = now_fn()
    local has_target = false
    do
        local okt, t2 = pcall(rage.get_target)
        has_target = okt and t2 ~= nil
    end

    -- level pitch: цель выше ~1 студа над глазами -> питч в ноль (unsyk)
    local level = false
    if C.up_fix and has_target then
        local okt, t2 = pcall(rage.get_target)
        if okt and type(t2) == "table" and t2.aim_point then
            local lps = get_lp_self(now2)
            local okl, lpos2 = pcall(entity.get_player_position, lps)
            if okl and lpos2 then
                level = (t2.aim_point.Y - (lpos2.Y + 1.5)) > 1
            end
        end
    end

    -- Dodge AA заменяет обычный AA целиком (unsyk)
    if xp_tick and manual_dir == nil then
        local okd, dodged = pcall(xp_tick, tick, now2, has_target)
        if okd and dodged then
            base_name_out = "DODGE"
            return
        end
    end

    ------------------------------------------------------------ pitch
    local pm = C.pitch_sel
    if scen_pitch and scen_pitch ~= "Default" then pm = scen_pitch end
    pitch_timer = pitch_timer + 1
    if pm == "Random" then
        if pitch_timer >= 6 then
            pitch_timer = 0
            pitch_value = pick(PITCHES)
        end
    elseif pm == "Alternate" then
        pitch_value = (tick % 2 == 0) and 89 or -89
    elseif pm == "Down" then
        pitch_value = -89
    elseif pm == "Up" then
        pitch_value = 89
    else
        pitch_value = 0
    end

    if flick_ticks > 0 then
        if pitch_value < -20 then
            pitch_value = 89
        elseif pitch_value > 20 then
            pitch_value = -89
        else
            pitch_value = (flick_up and 1 or -1) * 89
        end
    end
    if level then pitch_value = 0 end -- цель сверху: не торчим макушкой
    aa.override_pitch(pitch_value)

    if C.fp_on then
        fp_timer = fp_timer + 1
        if fp_timer >= 5 then
            fp_timer = 0
            fp_value = (m_random() < 0.5 and -1 or 1) * m_random(5, C.fp_range or 20)
        end
        aa.override_fake_pitch(fp_value)
        -- угол фейк-питча ставится отдельным вызовом (AntiResolver 2.0)
        pcall(aa.override_fake_pitch_angle, m_max(-20, m_min(20, fp_value)))
        fp_was_on = true
    else
        aa.override_fake_pitch(nil)
        if fp_was_on then
            pcall(aa.override_fake_pitch_angle, nil)
            fp_was_on = false
        end
    end

    ------------------------------------------------------------ jitter
    local jit = jitter_value(C.jit_mode, C.jit_range or 45, tick)
    aa.override_yaw_modifier(function(t, baseYaw)
        return jit
    end)

    ------------------------------------------------------------ desync
    if C.ds_on then
        local amt  = scen_ds or C.ds_amount or 86
        local dm   = C.ds_mode
        ds_timer = ds_timer + 1
        local every = m_max(2, C.ds_switch or 8)

        -- инверт: F-кей / авто-инверт
        if kb(m_invert) then
            ds_side = true
        elseif manual_dir == "Right" then
            ds_side = false
        elseif manual_dir == "Left" then
            ds_side = true
        end

        -- авто-инверт (release 1.1.0)
        local n = C.auto_inv or 0
        if n > 0 and tick >= next_flip then
            auto_flip = m_random() < 0.5
            next_flip = tick + m_random(m_max(1, n - 2), n + 3)
            ds_side = auto_flip
        end

        if dm == "Jitter" then
            if ds_timer >= every then
                ds_timer = 0
                ds_side = not ds_side
            end
        elseif dm == "Delayed" then
            -- delayed flip с рандомной задержкой (unsyk)
            if ds_timer >= m_max(1, (C.ds_switch or 8) + m_random(0, 6)) then
                ds_timer = 0
                ds_side = not ds_side
            end
        elseif dm == "Random" or dm == "Fake forward" or dm == "Asymmetric" then
            if ds_timer >= every then
                ds_timer = 0
                ds_side = m_random() < 0.5
            end
        end

        aa.override_body_yaw(true)
        aa.override_inverter(ds_side)
        aa.override_desync_limits(amt, amt)

        if dm == "Fake forward" then
            aa.override_desync(m_random(4, 14), amt)
        elseif dm == "Asymmetric" then
            -- фейк прыгает в диапазоне, реал на лимите
            aa.override_desync(amt * (ds_side and 1 or -1), m_random(m_floor(amt * 0.4), amt))
        end
    else
        aa.override_body_yaw(false)
    end

    if C.roll_mode and C.roll_mode ~= "Off" then
        -- Roll / Extended Angles (AntiResolver 2.0): enabled+angle, ±100
        local amt = m_min(100, C.roll_amt or 85)
        local roll = nil
        if amt > 0 then
            if C.roll_mode == "Static" then
                roll = amt
            elseif C.roll_mode == "Follow Inverter" then
                roll = ds_side and -amt or amt
            elseif C.roll_mode == "Opposite Inverter" then
                roll = ds_side and amt or -amt
            elseif C.roll_mode == "Jitter" then
                roll = (m_floor(tick / m_max(1, C.roll_per or 4)) % 2 == 0) and amt or -amt
            elseif C.roll_mode == "Sway" then
                roll = m_floor(m_sin(tick * 3.14159 / m_max(1, C.roll_per or 4)) * amt + 0.5)
            end
        end
        if roll ~= nil then
            pcall(aa.override_extended_angles_enabled, true)
            aa.override_extended_angles(roll)
            roll_was_on = true
        elseif roll_was_on then
            aa.override_extended_angles(nil)
            pcall(aa.override_extended_angles_enabled, nil)
            roll_was_on = false
        end
    elseif roll_was_on then
        aa.override_extended_angles(nil)
        pcall(aa.override_extended_angles_enabled, nil)
        roll_was_on = false
    end

    -- Peek AA + On-shot AA поверх обычного AA (unsyk)
    if xp_after_desync then
        pcall(xp_after_desync, tick, now2, has_target, manual_dir)
    end

    -------------------------------------------------------- fake lag
    -- release 1.1.0: Fluctuate/Adaptive + DT-aware + cut while shooting
    local lag = 0
    if C.lag_on then
        local hi = C.lag_max or 12
        local lo = m_min(C.lag_min or 4, hi)
        local lm = C.lag_mode

        if lm == "Static" then
            lag = hi
        elseif lm == "Random" then
            lag = m_random(lo, hi)
        elseif lm == "Adaptive" then
            lag = (spd > 5) and hi or lo
        else -- Fluctuate: флип hi/lo на границе пакета
            local choking = false
            do
                local okc, c2 = pcall(aa.is_fake_lag_choking)
                choking = okc and c2 or false
            end
            if lag_prev_choking and not choking then lag_flip = not lag_flip end
            lag_prev_choking = choking
            lag = lag_flip and hi or lo
        end

        -- DT-aware: душим меньше, когда играем с даблтапом
        if C.dt_aware then
            local okdt, dton = pcall(rage.is_double_tap_charged)
            if okdt then
                -- заряжен DT -> почти не душим, чтобы не рвать тикбейс
                if C.dt_nolag and dton then
                    local okt, tgt = pcall(rage.get_target)
                    if okt and tgt then
                        lag = 0
                    end
                end
                lag = m_min(lag, C.dt_lag or 1)
            end
        end

        -- стреляем -> не душим (иначе DT/фейк-лаг мешают выстрелу)
        if C.shoot_cut then
            local okt2, tgt2 = pcall(rage.get_target)
            if okt2 and tgt2 then
                local okd, dcharge = pcall(rage.get_double_tap_charge)
                if okd and dcharge and dcharge >= 14 then
                    lag = 0
                else
                    lag = m_min(lag, 2)
                end
            end
        end
    end

    aa.override_fake_lag(lag > 0)
    aa.override_fake_lag_limit(lag)
    aa.override_fake_lag_variability(C.lag_var or 35)

    base_name_out = base_name
    scen_ds_out   = scen_ds
    ds_side_global = ds_side   -- живой снапшот для on-shot/peek (part4)
end

-- экспорт для part4 (dodge threat / телепорты)
nearest_enemy_global = nearest_enemy

-- снапшот стороны обновляется в конце aa_tick (см. ds_side_global выше)

-- свой выстрел -> флик питча + defensive по выстрелу
client.set_event_callback("aim_fire", function()
    local now = now_fn()
    if C.aa_on and C.flick_shot then
        local tmin, tmax = C.flick_min or 4, C.flick_max or 10
        if tmin > tmax then tmin, tmax = tmax, tmin end
        flick_ticks = m_random(tmin, tmax)
        flick_up = m_random() < 0.5
    end
    if C.aa_on and C.def_on and C.def_trig_fire then
        trigger_defensive(globals.tickcount(), "On Fire")
    end
end)


-- ================================================================
-- 3. РЕЗОЛВЕР  (ultimate_resolver v12 + Bayes из release 1.1.0)
--    Состояния и т.п. объявлены глобально: panic-кнопка из секции
--    Display должна сбрасывать тот же самый state.
-- ================================================================

states = {}
focus_player, focus_state = nil, nil
applied_min, applied_hc = -1, -1
local plist_fails = 0

-- Оружие ---------------------------------------------------------
local wep_name, wep_class, last_wep_t = "", 0, -1
local IGNORE = { "knife", "bayonet", "zeus", "taser", "grenade", "molotov", "flash", "smoke", "decoy" }

local function refresh_weapon()
    local ok, w = pcall(client.get_weapon)
    local n = ""
    if ok and type(w) == "table" and w.name then n = s_lower(tostring(w.name)) end
    if n == wep_name then return end
    wep_name = n
    wep_class = 0
    for i = 1, #IGNORE do
        if s_find(n, IGNORE[i], 1, true) then wep_class = 3 return end
    end
    if s_find(n, "ssg", 1, true) or s_find(n, "scout", 1, true)
       or s_find(n, "awp", 1, true) or s_find(n, "snip", 1, true) then
        wep_class = 1
    elseif s_find(n, "deagle", 1, true) or s_find(n, "desert", 1, true)
       or s_find(n, "revolver", 1, true) then
        wep_class = 2
    end
end

local head_dmg_max = {
    ["ssg 08"] = 143, ["ssg08"] = 143, ["scout"] = 143,
    ["desert eagle"] = 153, ["deagle"] = 153, ["revolver"] = 153,
}
local function head_threshold(n)
    local prev = head_dmg_max[n] or 0
    if prev > 0 then return prev * 0.6 end
    return 45
end

-- Нативные сеттеры: только числа, dirty-check, pcall -------------
local function set_min(v)
    v = m_floor(tonumber(v) or 1)
    if v < 1 then v = 1 end
    if applied_min ~= v then
        local ok = pcall(rage.override_min_damage, v)
        if ok then applied_min = v end
    end
end
set_min_global = set_min -- экспорт для part4 (no-spread / DT peek / rage tweaks)

local function set_hc(v)
    v = m_floor(tonumber(v) or 70)
    if v < 1 then v = 1 end
    if applied_hc ~= v then
        local ok = pcall(rage.override_hitchance, v)
        if ok then applied_hc = v end
    end
end
set_hc_global = set_hc -- экспорт для part4

local PK = {
    [1] = "Force body yaw",
    [2] = "Override yaw offset",
    [3] = "Override prefer body aim",
    [4] = "Override safe point",
    [5] = "Override resolver",
}

local function pset(p, s, i, v)
    local a = s.app
    if a[i] ~= v then
        local ok = pcall(plist.set, p, PK[i], v)
        if ok then
            a[i] = v
        else
            plist_fails = plist_fails + 1
            if plist_fails == 1 or plist_fails % 100 == 0 then
                pcall(client.error, "[pena] plist.set fail #" .. plist_fails)
            end
        end
    end
end

local function clear_app(s)
    local a = s.app
    a[1], a[2], a[3], a[4], a[5] = nil, nil, nil, nil, nil
end

-- Состояния: единый ключ (слот) ----------------------------------
local slot_fn = nil
do
    local ok, f = pcall(function() return entity.get_player_slot end)
    if ok and type(f) == "function" then slot_fn = f end
end

local function key_of(t)
    if type(t) == "number" then return "S" .. t end
    if slot_fn then
        local ok, slot = pcall(slot_fn, t)
        if ok and type(slot) == "number" then return "S" .. slot end
    end
    return t
end
key_of_global = key_of -- экспорт для part4 (детектор телепортов)

local function state_for(t)
    local k = key_of(t)
    local s = states[k]
    if not s then
        s = {
            miss = 0, soft = 0, consec = 0, stage = 1, side = 1,
            last_offset = 0, last_miss_angle = nil,
            mring = {}, mring_i = 0,
            angle_score = {},
            last_mag = nil, mag = 0,
            eh = {}, eh_n = 0, eh_i = 0,
            jit_score = 0, jit_prev_eye = nil, jit_last_sign = nil, jit_signs = 0,
            last_lby = 0, lby_change = 0, spin_score = 0, air_lby = nil,
            last_crouch = nil, crouch_flips = 0, crouch_flip_t = 0,
            aa_votes = 0, aa_off = false,
            last_activity = 0, last_miss_time = 0, shot_lock_until = 0,
            is_air = false, is_moving = false, is_crouching = false,
            is_free = false, is_lethal = false, is_waiting = false,
            next_think = 0, next_anim_t = 0, next_tw_t = 0, next_focus = 0,
            anim = nil, anim_ok = true, anim_fail = 0, twist = nil,
            seen = 0, app = {}, info = nil, info_t = -1,
            mode = "", player = nil,
            bayes = nil,
        }
        states[k] = s
    end
    if s.player == nil and type(t) ~= "number" then s.player = t end
    return s
end

local function info_of(p, s, now)
    if s.info_t ~= now then
        local ok, i = pcall(entity.get_info, p)
        s.info = ok and i or nil
        s.info_t = now
    end
    return s.info
end

local function anim_of(p, s, now)
    if not C.rs_anim or not s.anim_ok then return nil end
    if now >= s.next_anim_t then
        s.next_anim_t = now + 0.1
        local ok, a = pcall(entity.get_anim_state, p)
        if ok and type(a) == "table" then
            s.anim = a
        else
            s.anim_fail = s.anim_fail + 1
            if s.anim_fail >= 5 then s.anim_ok = false end
        end
    end
    return s.anim
end

local function alive_of(p)
    if not p then return false end
    local ok, v = pcall(entity.is_alive, p)
    if ok then return v and true or false end
    return false
end

-- Десинк врага: 3 источника (delta -> twist -> animstate) --------
local function desync_mag(p, s, info, now)
    local d = info and info.desync_delta
    if type(d) == "number" and m_abs(d) > 0 then
        return m_abs(d), d
    end
    local t = info and info.twist_deg
    if type(t) ~= "number" then
        if now >= s.next_tw_t then
            s.next_tw_t = now + 0.1
            local ok, tw = pcall(entity.get_player_twist_deg, p)
            if ok and type(tw) == "number" then s.twist = tw else s.twist = nil end
        end
        t = s.twist
    end
    if type(t) == "number" and m_abs(t) > 0 then
        return m_abs(t), t
    end
    local a = s.anim
    if a and type(a.desync) == "number" and m_abs(a.desync) > 0 then
        return m_abs(a.desync), a.desync
    end
    return 0, 0
end

-- Детекторы ------------------------------------------------------
local function detect_fd(s, info, now)
    if not C.rs_fd then s.crouch_flips = 0 return false end
    local crouching = info.is_crouching and true or false
    if s.last_crouch == nil then
        s.last_crouch = crouching
        s.crouch_flips = 0
        s.crouch_flip_t = now
        return false
    end
    if crouching ~= s.last_crouch then
        s.crouch_flips = s.crouch_flips + 1
        s.last_crouch = crouching
    end
    local pos = info.position
    if pos then
        local py = v3y(pos)
        if s.last_pos_y and py then
            local dy = m_abs(py - s.last_pos_y)
            if dy > 2.5 and dy < 20 then s.crouch_flips = s.crouch_flips + 0.5 end
        end
        s.last_pos_y = py
    end
    if now - s.crouch_flip_t > 1.0 then
        s.crouch_flips = m_max(0, s.crouch_flips - 1)
        s.crouch_flip_t = now
    end
    if s.crouch_flips >= 3 then
        return true
    end
    return false
end

local function detect_spin(s, info)
    if not info or not info.lby then return false end
    if (info.speed or 0) > 1.5 then
        s.last_lby = info.lby
        s.spin_score = m_max(0, s.spin_score - 1)
        return false
    end
    if s.last_lby ~= 0 then
        local d = ang_diff(info.lby, s.last_lby)
        if d > 15 and d < 100 then
            s.spin_score = m_min(10, s.spin_score + 2)
        elseif d > 2 then
            s.spin_score = m_max(0, s.spin_score - 0.5)
        end
    end
    s.last_lby = info.lby
    return s.spin_score >= 5
end

local function detect_free(s, info, dir_to_me)
    if not C.rs_free then return false end
    if not dir_to_me then return false end
    if (info.speed or 0) > 1.5 then return false end
    if (s.mag or 0) >= 30 then return false end
    local d = ang_diff(info.lby or 0, dir_to_me)
    if d > 45 and d < 135 then return true end
    return false
end

-- Джиттер: сэмпл глаза + круговое среднее ------------------------
local function jitter_sample(s, info)
    local eye = info.yaw
    if type(eye) ~= "number" then return end
    if s.jit_prev_eye then
        local d = wrap180(eye - s.jit_prev_eye)
        local ad = m_abs(d)
        if ad > 3 then
            local sign = 1
            if d < 0 then sign = -1 end
            if sign == s.jit_last_sign then
                s.jit_signs = 0
            else
                s.jit_signs = s.jit_signs + 1
            end
            s.jit_last_sign = sign
            if s.jit_signs >= 4 and ad <= 60 then
                s.jit_score = m_min(10, s.jit_score + 1)
                s.jit_signs = 0
            end
        elseif s.jit_score > 0 then
            s.jit_score = m_max(0, s.jit_score - 0.25)
        end
    end
    s.jit_prev_eye = eye
    local i = s.eh_i + 1
    if i > 8 then i = 1 end
    s.eh_i = i
    s.eh[i] = eye
    if s.eh_n < 8 then s.eh_n = s.eh_n + 1 end
end

local function eye_average(s)
    local n = s.eh_n
    if n < 4 then return nil end
    local sx, sy = 0, 0
    for i = 1, n do
        local a = m_rad(s.eh[i] or 0)
        sx = sx + m_cos(a)
        sy = sy + m_sin(a)
    end
    if sx == 0 and sy == 0 then return nil end
    return m_deg(m_atan2(sy, sx))
end

-- BAYES: markov-обучение углов по хит/мисс (release 1.1.0) -------
-- бины по 10° в диапазоне [-90..90] -> 18 бинов
local NB, BW = 18, 10
local function bin_of(a)
    local v = a
    if v < -90 then v = -90 end
    if v > 89.99 then v = 89.99 end
    return m_floor((v + 90) / BW) + 1
end
local function center_of(b)
    return -90 + (b - 0.5) * BW
end

local function bump_row(t, k, b, inc)
    local row = t[k]
    if not row then row = {}; t[k] = row end
    row[b] = (row[b] or 0) + inc
end

local function bayes_new()
    return { seq = {}, c2 = {}, c1 = {}, c0 = {}, n0 = 0, w = {} }
end

local function bayes_observe(S, a)
    local b = bin_of(a)
    local sq = S.seq
    local n = #sq
    if n >= 2 then bump_row(S.c2, sq[n - 1] .. "," .. sq[n], b, 1) end
    if n >= 1 then bump_row(S.c1, sq[n], b, 1) end
    bump_row(S.c0, 0, b, 1)
    S.n0 = S.n0 + 1
    sq[n + 1] = b
    if #sq > 24 then table.remove(sq, 1) end
    -- затухание старой статистики
    if S.n0 % 40 == 0 then
        for _, tbl in ipairs({ S.c2, S.c1, S.c0 }) do
            for _, row in pairs(tbl) do
                for k, v in pairs(row) do row[k] = v * 0.7 end
            end
        end
    end
end

local function bayes_dist(S)
    local p = {}
    for b = 1, NB do p[b] = 0.02 end
    local sq = S.seq
    local n = #sq
    local function add(row, weight)
        if not row then return end
        local tot = 0
        for _, v in pairs(row) do tot = tot + v end
        if tot <= 0 then return end
        for b, v in pairs(row) do p[b] = p[b] + weight * v / tot end
    end
    add(S.c0[0], 0.25)
    if n >= 1 then
        local r1 = S.c1[sq[n]]
        if r1 then
            local tot = 0
            for _, v in pairs(r1) do tot = tot + v end
            add(r1, 0.55 * m_min(1, tot / 3))
        end
    end
    if n >= 2 then
        local r2 = S.c2[sq[n - 1] .. "," .. sq[n]]
        if r2 then
            local tot = 0
            for _, v in pairs(r2) do tot = tot + v end
            add(r2, 1.2 * m_min(1, tot / 3))
        end
    end
    return p
end

local function bayes_feedback(S, a, hit)
    local b = bin_of(a)
    for k = -1, 1 do
        local bb = b + k
        if bb >= 1 and bb <= NB then
            local f
            if hit then
                if k == 0 then f = 2.2 else f = 1.4 end
            else
                if k == 0 then f = 0.35 else f = 0.7 end
            end
            S.w[bb] = m_max(0.05, m_min(8, (S.w[bb] or 1) * f))
        end
    end
end

local function bayes_pick(S, avoid)
    local p = bayes_dist(S)
    local best, bs = nil, -1
    for b = 1, NB do
        local a = center_of(b)
        local s = p[b] * (S.w[b] or 1)
        if avoid and avoid(a) then s = s * 0.15 end
        if s > bs then bs, best = s, a end
    end
    return best
end

-- Кандидаты: скоринг + детерминированный выбор -------------------
local cand_v, cand_p, cand_n = {}, {}, 0
local cand_seen, cand_gen = {}, 0

local function bump_score(s, angle, d)
    local k = m_floor(angle + 0.5) + 181
    if k < 1 then k = 1 elseif k > 361 then k = 361 end
    local v = (s.angle_score[k] or 0) + d
    if v > 30 then v = 30 elseif v < -20 then v = -20 end
    s.angle_score[k] = v
end

local function cpush(s, v, prio)
    if type(v) ~= "number" then return end
    if v ~= v then return end -- NaN
    v = wrap180(v)
    local k = m_floor(v + 0.5) + 181
    if k < 1 then k = 1 elseif k > 361 then k = 361 end
    if cand_seen[k] == cand_gen then return end
    cand_seen[k] = cand_gen
    local n = cand_n + 1
    cand_n = n
    cand_v[n] = v
    cand_p[n] = prio - (s.angle_score[k] or 0) * 0.8
end

local function build_candidates(s, info, mag, tw, eye_base)
    cand_gen = cand_gen + 1
    cand_n = 0

    local eye  = eye_base or (info.yaw or 0)
    local lby  = info.lby or 0
    local base = wrap180(lby - eye)
    local vel  = info.velocity
    local side = s.side or 1

    if s.is_moving and vel then
        local vx = v3x(vel)
        local vz = v3z(vel)
        if vx and vz then
            base = wrap180(m_deg(m_atan2(-vx, -vz)) - eye)
            cpush(s, base, 1)
        end
    elseif s.is_air and s.air_lby then
        base = wrap180(s.air_lby - eye)
    end

    cpush(s, base, 2)

    if type(tw) == "number" and m_abs(tw) >= 8 then
        cpush(s, tw, 3)
        cpush(s, -tw, 5)
    end

    cpush(s, wrap180(base + side * 58), 4)
    cpush(s, wrap180(base - side * 58), 6)
    cpush(s, side * 58, 7)
    cpush(s, -side * 58, 8)

    if mag >= 55 then
        cpush(s, wrap180(base + side * 86), 9)
        cpush(s, wrap180(base - side * 86), 10)
        cpush(s, side * 86, 11)
        cpush(s, -side * 86, 12)
    end

    cpush(s, 0, 13)

    -- зеркальный кандидат: после серии промахов часто выручает обратная
    -- сторона последнего ошибочного угла (вражеский резолвер флипает стороны)
    if (s.miss or 0) >= 2 and s.last_miss_angle ~= nil then
        cpush(s, wrap180(-s.last_miss_angle), 6.5)
    end

    if C.rs_jitter and mag > 5 then
        local mx = m_floor(mag)
        if mx > 6 then
            local lo = m_min(15, mx - 1)
            cpush(s, wrap180(base + side * m_random(lo, mx)), 14)
            cpush(s, wrap180(base - side * m_random(lo, mx)), 15)
        end
    end

    -- Bayes-кандидат: выученный угол по истории хит/мисс
    if C.rs_bayes and s.bayes and s.bayes.n0 >= 8 then
        local lma = s.last_miss_angle
        local b_off = bayes_pick(s.bayes, function(a)
            return lma ~= nil and ang_diff(a, lma) <= 4
        end)
        if b_off then cpush(s, b_off, 2.5) end -- оффсеты тоже относительно глаза
    end

    local a = s.anim
    if a then
        if type(a.goal_feet_yaw) == "number" and type(a.eye_angles_y) == "number" then
            local ab = wrap180(a.goal_feet_yaw - a.eye_angles_y)
            if m_abs(ab) < 90 then cpush(s, ab, 3) end
        end
        -- знаковый десинк из анимстейта: сам сдвиг показывает, куда ушёл фейк
        if type(a.desync) == "number" and m_abs(a.desync) >= 8 then
            cpush(s, a.desync, 4.5)
            cpush(s, -a.desync, 5.5)
        end
    end

    -- сортировка вставками по возрастанию приоритета
    local i = 2
    while i <= cand_n do
        local v, pr = cand_v[i], cand_p[i]
        local j = i - 1
        while j >= 1 and cand_p[j] > pr do
            cand_v[j + 1] = cand_v[j]
            cand_p[j + 1] = cand_p[j]
            j = j - 1
        end
        cand_v[j + 1] = v
        cand_p[j + 1] = pr
        i = i + 1
    end
end

local function pick_candidate(s, now)
    if cand_n == 0 then return 0 end
    local start = ((s.stage - 1) % cand_n) + 1
    if not C.rs_anti_brute then return cand_v[start] end
    -- избегаем не только последнего промаха, но и свежего кольца промахов
    -- (последние 3 промаха за 6с): по ним вражеский анти-брут палится быстрее
    local function blocked(v)
        if s.last_miss_angle ~= nil and ang_diff(v, s.last_miss_angle) <= 4 then
            return true
        end
        local mr = s.mring
        if mr then
            for q = 1, 3 do
                local e = mr[q]
                if e and e.a ~= nil and now - e.t < 6 and ang_diff(v, e.a) <= 4 then
                    return true
                end
            end
        end
        return false
    end
    local k = 0
    while k < cand_n do
        local i = ((start - 1 + k) % cand_n) + 1
        if not blocked(cand_v[i]) then return cand_v[i] end
        k = k + 1
    end
    return cand_v[start]
end

-- Обработка цели --------------------------------------------------
local lp, lp_pos = nil, nil
local lp_speed_cache, lp_state_code = 0, -1
local enemies, enemies_n = {}, 0
local next_list, rr_index = 0, 0
local next_lp, next_sweep, next_perf = 0, 0, 0
local low_fps, paused, was_enabled = false, false, true
local last_shot_t = -1

local function process_target(p, s, now, is_focus)
    local info = info_of(p, s, now)
    if not info then return end

    -- удержание угла после выстрела
    if now < s.shot_lock_until then
        pset(p, s, 1, true)
        pset(p, s, 2, s.last_offset or 0)
        return
    end

    -- фокус 32 Hz, фон по интервалу
    local iv
    if is_focus then
        iv = TICK * 2
    else
        iv = TICK
    end
    if s.is_waiting and iv > TICK * 2 then iv = TICK * 2 end
    if now < s.next_think and s.app[1] ~= nil then return end
    s.next_think = now + iv

    local prev_lby = s.last_lby
    if info.lby and prev_lby ~= 0 and ang_diff(info.lby, prev_lby) > 3 then
        s.lby_change = now
    end

    local vel = info.velocity
    local spd = info.speed or 0
    local vy = v3y(vel)

    s.is_air       = (C.rs_track_air and (info.is_in_air or m_abs(vy) > 2)) and true or false
    s.is_moving    = (C.rs_track_move and spd > 1.5) and true or false
    s.is_crouching = info.is_crouching and true or false

    if not s.is_air and info.lby then s.air_lby = info.lby end

    -- распад промахов
    if s.miss > 0 and now - s.last_activity > (C.rs_decay or 3) then
        s.miss = s.miss - 1
        s.consec = 0
        s.last_activity = now
    end

    anim_of(p, s, now)

    -- величина десинка + резет на скачке
    local mag, tw = desync_mag(p, s, info, now)
    if s.last_mag and m_abs(mag - s.last_mag) > 20 then
        s.angle_score = {}
        s.miss, s.consec, s.jit_score = 0, 0, 0
        s.bayes = bayes_new()
    end
    s.last_mag = mag
    s.mag = mag

    -- джиттер: усреднённый глаз
    local eye_base = info.yaw or 0
    if s.jit_score >= 3 and s.eh_n >= 6 then
        local avg = eye_average(s)
        if avg then eye_base = avg end
    end

    -- AA-Off детекция с гистерезисом
    if C.rs_aaoff then
        if mag < 4 then
            s.aa_votes = m_min(s.aa_votes + 1, 64)
        else
            s.aa_votes = 0
        end
        s.aa_off = s.aa_votes >= 16
    else
        s.aa_votes, s.aa_off = 0, false
    end

    -- направление на нас + летальная дистанция
    local dxz2, dir_to_me = 0, nil
    if lp_pos and info.position then
        local dx = v3x(lp_pos) - v3x(info.position)
        local dz = v3z(lp_pos) - v3z(info.position)
        dxz2 = dx * dx + dz * dz
        if dxz2 > 1 then dir_to_me = m_deg(m_atan2(-dx, -dz)) end
    end
    s.is_lethal = false
    if dxz2 > 0 and dir_to_me then
        local lim = 45
        if dxz2 < lim * lim and ang_diff(info.yaw or 0, dir_to_me) < 60 then
            s.is_lethal = true
        end
    end

    local is_fd   = detect_fd(s, info, now)
    local is_spin = detect_spin(s, info)
    local is_free = detect_free(s, info, dir_to_me)
    s.is_free = is_free

    -- наблюдение для Bayes (угол относительно глаза)
    if C.rs_bayes then
        if not s.bayes then s.bayes = bayes_new() end
        bayes_observe(s.bayes, s.last_offset or 0)
    end

    -- выбор угла
    local offset
    if s.aa_off then
        local o = wrap180((info.lby or 0) - eye_base)
        if m_abs(o) > 45 then o = 0 end
        offset = o
        s.mode = "AAOFF"
    elseif is_fd or is_spin then
        build_candidates(s, info, mag, tw, eye_base)
        offset = pick_candidate(s, now)
        if is_fd then s.mode = "FD" else s.mode = "SPIN" end
    else
        local lb = nil
        if not s.is_moving and not s.is_air and info.lby
           and prev_lby ~= 0 and now - s.lby_change < 0.25 then
            lb = wrap180(info.lby - eye_base)
        end
        if lb then
            offset = lb
            s.mode = "LBY"
        else
            build_candidates(s, info, mag, tw, eye_base)
            offset = pick_candidate(s, now)
            if is_free then s.mode = "FREE"
            elseif s.is_air then s.mode = "AIR"
            elseif s.is_moving then s.mode = "MOVE"
            else s.mode = "STAND" end
        end
    end

    s.last_angle = offset
    s.last_offset = offset

    -- BAim
    local baim_ready, is_waiting = false, false
    if s.miss >= (C.rs_baim_at or 2) then
        if now - s.last_miss_time >= (C.rs_baim_wait or 150) * 0.001 then
            baim_ready = true
        else
            is_waiting = true
        end
    end
    s.is_waiting = is_waiting

    local force = baim_ready or is_fd or is_free or is_spin
    s.force_baim_active = force

    -- сейф-поинт только на летальной дистанции стоя
    local safe = s.is_lethal
    if lp_speed_cache > 1.5 or lp_state_code == 1 or lp_state_code == 2 or lp_state_code == 3 then
        safe = false
    end

    pset(p, s, 1, true)
    pset(p, s, 2, offset)
    pset(p, s, 3, force and "Force" or "-")
    pset(p, s, 4, safe and "Force" or "-")
    -- rs_replace: выключаем встроенный брутфорс для перекрытой цели, чтобы
    -- он не перетирал углы Lua-резолвера (plist и так авторитетнее)
    pset(p, s, 5, not (C.rs_replace == true))
end

-- События выстрелов ----------------------------------------------
local function evt_target(e)
    if type(e) == "table" then return e.target end
    return e
end

client.set_event_callback("aim_fire", function(e)
    local now = now_fn()
    local t = evt_target(e)
    if not t then return end
    local s = state_for(t)
    s.shot_lock_until = now + (C.rs_hold or 3) * TICK
    s.next_think = 0
    last_shot_t = now
    refresh_weapon()
end)

client.set_event_callback("aim_hit", function(a, b, c)
    local t = evt_target(a)
    if not t then return end
    local dmg, hitbox = 0, ""
    if type(a) == "table" then
        dmg = a.damage or 0
        hitbox = a.hitbox
    else
        hitbox = b
        dmg = c or 0
    end
    local s = state_for(t)
    local now = now_fn()
    s.last_activity = now
    s.next_think = 0

    local is_head = false
    if hitbox ~= nil and s_lower(tostring(hitbox)) == "head" then is_head = true end

    -- soft-miss: попали в голову, но урон ниже порога -> угол неверный
    local soft = false
    if is_head then
        local thr = head_threshold(wep_name)
        if dmg > (head_dmg_max[wep_name] or 0) then head_dmg_max[wep_name] = dmg end
        if dmg < thr then
            soft = true
            s.soft = s.soft + 1
            bump_score(s, s.last_angle or 0, -1)
            if C.rs_bayes and s.bayes then bayes_feedback(s.bayes, s.last_angle or 0, false) end
            if s.soft >= 2 then
                s.soft = 0
                s.miss = s.miss + 1
                s.consec = s.consec + 1
                s.stage = s.stage + 1
                s.last_miss_time = now
                s.last_miss_angle = s.last_angle
                if s.last_angle ~= nil then
                    local mi = (s.mring_i or 0) + 1
                    if mi > 3 then mi = 1 end
                    s.mring_i = mi
                    s.mring[mi] = { a = s.last_angle, t = now }
                end
                if s.stage > 6 then
                    s.stage = 1
                    s.side = -(s.side or 1)
                end
                if s.consec >= 3 then
                    s.consec = 0
                    s.side = -(s.side or 1)
                    s.stage = 1
                end
            end
        end
    end

    if not soft then
        s.miss, s.soft, s.consec = 0, 0, 0
        s.stage = 1
        s.mring, s.mring_i = {}, 0
        bump_score(s, s.last_angle or 0, 3)
        if C.rs_bayes and s.bayes then bayes_feedback(s.bayes, s.last_angle or 0, true) end
    end
end)

client.set_event_callback("aim_miss", function(a, b, c, d)
    local t = evt_target(a)
    if not t then return end
    local reason = nil
    if type(a) == "table" then
        reason = a.reason
    else
        reason = d or b
    end
    if reason ~= nil and reason ~= "resolver" then return end
    local s = state_for(t)
    local now = now_fn()
    s.miss = s.miss + 1
    s.consec = s.consec + 1
    s.stage = s.stage + 1
    s.last_activity = now
    s.last_miss_time = now
    s.next_think = 0
    s.last_miss_angle = s.last_angle
    if s.last_angle ~= nil then
        local mi = (s.mring_i or 0) + 1
        if mi > 3 then mi = 1 end
        s.mring_i = mi
        s.mring[mi] = { a = s.last_angle, t = now }
    end
    bump_score(s, s.last_angle or 0, -1.5)
    if C.rs_bayes and s.bayes then bayes_feedback(s.bayes, s.last_angle or 0, false) end
    if s.stage > 6 then
        s.stage = 1
        s.side = -(s.side or 1)
    end
    if s.consec >= 3 then
        s.consec = 0
        s.side = -(s.side or 1)
        s.stage = 1
    end
    dbg(s_format("MISS @%.0f%s -> stage %d side %d", s.last_angle or 0, DEG, s.stage, s.side or 1))
end)

-- новый раунд: чистим состояние резолвера и все plist-оверрайды
client.set_event_callback("round_start", function()
    pcall(plist.reset_all)
    pcall(rage.reset)
    for _, s in pairs(states) do clear_app(s) end
    states = {}
    focus_player, focus_state = nil, nil
    applied_min, applied_hc = -1, -1
    rr_index = 0
end)

-- Главный тик резолвера ------------------------------------------
local function resolver_tick(now)
    if not C.rs_on then
        if was_enabled then
            was_enabled = false
            pcall(plist.reset_all)
            pcall(rage.reset)
            applied_min, applied_hc = -1, -1
            for _, s in pairs(states) do clear_app(s) end
            focus_player, focus_state = nil, nil
            lp_state_code = -1
        end
        return
    end
    was_enabled = true

    if now - last_wep_t >= 0.25 then last_wep_t = now refresh_weapon() end

    if wep_class == 3 then
        lp_state_code = -1
        focus_player, focus_state = nil, nil
        return
    end

    -- локальный игрок (под pcall, кеш 1с)
    if not lp or now >= next_lp then
        next_lp = now + 1.0
        local ok, p2 = pcall(entity.get_local_player)
        if ok then lp = p2 end
    end
    local li = nil
    if lp then
        local ok, i2 = pcall(entity.get_info, lp)
        if ok then li = i2 end
    end
    lp_pos = li and li.position or nil

    local spd = (li and li.speed) or 0
    local lv = li and li.velocity
    local lvy = lv and (lv.y or lv.Y) or 0
    local air = false
    if li and (li.is_in_air or m_abs(lvy) > 2) then air = true end
    local cr = (li and li.is_crouching) and true or false
    lp_speed_cache = spd

    if air then
        lp_state_code = cr and 1 or (spd > 11 and 2 or 3)
    elseif cr then
        lp_state_code = 4
    elseif spd > 11 then
        lp_state_code = 5
    elseif spd > 5 then
        lp_state_code = 6
    elseif spd > 1.5 then
        lp_state_code = 7
    else
        lp_state_code = 0
    end

    if C.rs_move_pause and (air or spd > 1.5) then
        if not paused then
            paused = true
            pcall(plist.reset_all)
            for _, s in pairs(states) do clear_app(s) end
            focus_player, focus_state = nil, nil
        end
        return
    end
    paused = false

    -- min damage: всегда число (фикс дедлока из v12)
    local md = C.rs_min_dmg or 20
    local fp = focus_player
    if fp then
        local fs = state_for(fp)
        if C.rs_dyn_dmg and alive_of(fp) then
            local ti = info_of(fp, fs, now)
            local hp = ti and ti.health
            if type(hp) == "number" and hp > 0 then
                hp = m_ceil(hp)
                if wep_class == 1 then
                    md = m_min(hp, 150)
                elseif wep_class == 2 then
                    md = m_min(m_max(1, m_ceil(hp * 0.6)), 100)
                else
                    md = m_min(hp, 100)
                end
            end
        end
        if fs.force_baim_active then md = m_min(md, 55) end
    end
    set_min(md)

    -- активная цель: 32 Hz + 0.3с после выстрела
    if (now - last_shot_t < 0.3) or (now >= (focus_state and focus_state.next_focus or 0)) then
        local ok, snap = pcall(rage.get_target)
        local np = nil
        if ok and snap then np = snap.player end
        fp = np
        focus_player = fp
        focus_state = nil
        if fp then
            focus_state = state_for(fp)
            focus_state.next_focus = now + TICK * 2
        end
    end

    -- авто-троттлинг при низком FPS
    if C.rs_throttle and now >= next_perf then
        next_perf = now + 0.25
        local ok, ft = pcall(globals.frametime)
        if ok and type(ft) == "number" and ft > 0.022 then
            low_fps = true
        else
            low_fps = false
        end
    end
    local bg = C.rs_budget or 1
    if low_fps then bg = 0 end

    -- список врагов (кеш)
    if now >= next_list then
        next_list = now + TICK * 4
        local ok, list = pcall(entity.get_enemies)
        local old = enemies_n
        enemies_n = 0
        if ok and list then
            for i = 1, #list do
                enemies_n = enemies_n + 1
                enemies[enemies_n] = list[i]
            end
        end
        local i = enemies_n + 1
        while i <= old do
            enemies[i] = nil
            i = i + 1
        end
        if rr_index > enemies_n then rr_index = 0 end
    end

    -- фокус-цель каждый тик
    if fp then
        if alive_of(fp) then
            local s = state_for(fp)
            s.seen = now
            local fi = info_of(fp, s, now)
            if fi then jitter_sample(s, fi) end
            process_target(fp, s, now, true)
        else
            local k = key_of(fp)
            local s = states[k]
            if s then
                if s.app[1] ~= nil then pcall(plist.reset, fp) end
                states[k] = nil
            end
            focus_player, focus_state = nil, nil
        end
    end

    -- фон: round-robin с бюджетом
    if bg > 0 and enemies_n > 0 then
        local done, scanned = 0, 0
        while done < bg and scanned < enemies_n do
            scanned = scanned + 1
            rr_index = rr_index + 1
            if rr_index > enemies_n then rr_index = 1 end
            local p = enemies[rr_index]
            if p and p ~= fp then
                if alive_of(p) then
                    local s = state_for(p)
                    s.seen = now
                    process_target(p, s, now, false)
                    done = done + 1
                else
                    local k = key_of(p)
                    local s = states[k]
                    if s then
                        if s.app[1] ~= nil then pcall(plist.reset, p) end
                        states[k] = nil
                    end
                end
            end
        end
    end

    -- уборка состояний
    if now >= next_sweep then
        next_sweep = now + 3.0
        for k, s in pairs(states) do
            if now - (s.seen or 0) > 8.0 then
                if s.app[1] ~= nil and s.player then pcall(plist.reset, s.player) end
                states[k] = nil
            end
        end
    end
end

-- ================================================================
-- 4. CLANTAG (killfeed_nick_animation) + HITSOUND (messag1e)
-- ================================================================

local CT_TEXT = "never,win" -- фиксированный тег

local function ct_normalize(text)
    if type(text) ~= "string" or #text == 0 then return CT_TEXT end
    return text:sub(1, 32)
end

-- генераторы кадров анимации (Typewriter исключён из рандома, но
-- генератор оставлен: вдруг пригодится для кастома)
local CT_GENERATORS = {
    Shrink = function(text)
        local frames = {}
        for i = #text, 1, -1 do frames[#frames + 1] = text:sub(1, i) end
        frames[#frames + 1] = ""
        return frames
    end,
    Bounce = function(text)
        local frames = {}
        for i = #text, 1, -1 do frames[#frames + 1] = text:sub(1, i) end
        for i = 2, #text do frames[#frames + 1] = text:sub(1, i) end
        return frames
    end,
    Typewriter = function(text)
        local frames = {}
        for i = 1, #text do frames[#frames + 1] = text:sub(1, i) end
        for i = 2, #text do frames[#frames + 1] = text:sub(i) end
        frames[#frames + 1] = ""
        return frames
    end,
    Random = function(text)
        local frames = {}
        for _ = 1, 14 do frames[#frames + 1] = string.rep("#", m_random(1, #text)) end
        return frames
    end,
    Blink = function(text) return { text, text, "", "" } end,
}

-- режимы для рандома (Static и Typewriter исключены)
local CT_MODES = { "Shrink", "Bounce", "Random", "Blink", "Marquee" }
-- окно реролла режима, сек
local CT_REROLL_MIN, CT_REROLL_MAX = 8.0, 20.0

local ct_state = { style = nil, next_reroll = 0 }

local function ct_pick_style()
    return CT_MODES[m_random(1, #CT_MODES)]
end

-- случайное время кадра: 80..2000 мс (как бывший слайдер Frame speed)
local function ct_pick_speed()
    return m_random(80, 2000) / 1000
end

local function apply_clantag()
    -- тег всегда включён: never,win + случайный режим и время кадра
    local text  = ct_normalize(CT_TEXT)
    local style = ct_state.style or ct_pick_style()
    ct_state.style = style
    -- движок клампит интервал к [0.05, 5.0]; сервер режет выше 12 pkt/s
    local speed = m_max(0.05, m_min(5.0, ct_pick_speed()))
    if style == "Marquee" then
        pcall(clantag.set, text, "marquee", speed)
    else
        local gen = CT_GENERATORS[style]
        if gen then pcall(clantag.set_frames, gen(text), speed) end
    end
end

-- реролл: периодически меняем режим (и время кадра — оно берётся
-- заново в apply_clantag при каждой смене)
local function ct_tick(now)
    if now >= ct_state.next_reroll then
        ct_state.next_reroll = now + CT_REROLL_MIN + m_random() * (CT_REROLL_MAX - CT_REROLL_MIN)
        local old = ct_state.style
        ct_state.style = ct_pick_style()
        if old ~= ct_state.style then apply_clantag() end
    end
end

local function apply_hitsound()
    if not C.hs_on then
        pcall(sounds.reset_hitsound)
        return
    end
    local id = hs_id_box:get()
    if type(id) ~= "string" or #id == 0 then id = C.hs_name end
    local vol = (C.hs_vol or 100) / 100
    local pitch = (C.hs_pitch or 100) / 100
    pcall(sounds.override_hitsound, id, vol, pitch)
end

hs_id_box:set_callback(apply_hitsound)
sec_hs:new_button("Apply hitsound now", apply_hitsound)

-- ================================================================
-- 5. ГЛАВНЫЙ ТИК + HUD + CLEANUP
-- ================================================================

events.on_tick(function(tick)
    local now = now_fn()

    if now >= next_cfg then
        next_cfg = now + 0.5
        refresh_cfg()
    end

    aa_tick(tick, now)
    resolver_tick(now)
    ct_tick(now) -- реролл режима/времени кадра клантега

    -- эксплойты (unsyk): no-spread / DT peek / телепорты,
    -- затем поверх min damage / hitchance резолвера
    if xp_tick_all then pcall(xp_tick_all, now) end
    if xp_apply_damage then pcall(xp_apply_damage, now) end
end)

client.set_event_callback("paint", function()
    -- точка прицела на цели
    if C.rs_on and C.rs_point and focus_player then
        local ok, snap = pcall(rage.get_target)
        if ok and snap and snap.aim_point then
            local ok2, sx, sy, on = pcall(render.world_to_screen, snap.aim_point)
            if ok2 and on and sx then
                pcall(render.circle, sx, sy, 7, color(60, 255, 140), 1.5)
                pcall(render.circle_filled, sx, sy, 2.5, color(60, 255, 140))
            end
        end
    end

    -- килл/хит эффекты (unsyk, render3d immediate mode)
    if xp_paint then pcall(xp_paint, now_fn()) end

    if not C.ind_on then return end
    if not C.aa_on then return end

    -- сторона десинка
    local side_txt = ds_side and "FAKE RIGHT" or "FAKE LEFT"
    local side_col = ds_side and 80 or 255
    local side_col2 = ds_side and 170 or 120

    pcall(render.indicator, 255, 255, 255, 255, "pena")
    if manual_dir then
        pcall(render.indicator, 255, 220, 90, 255, "MANUAL " .. string.upper(manual_dir))
    else
        pcall(render.indicator, 180, 180, 190, 255, base_name_out)
    end
    pcall(render.indicator, side_col, side_col2, 80, 255,
        s_format("%s [%d%s]", side_txt, scen_ds_out or C.ds_amount or 86, DEG))

    if scen_out then
        pcall(render.indicator, 200, 140, 255, 255, scen_out)
    end

    local choking = false
    do
        local ok, c2 = pcall(aa.is_fake_lag_choking)
        choking = ok and c2 or false
    end
    if choking then
        local okn, choked = pcall(aa.get_choked_ticks)
        local okt, ctgt = pcall(aa.get_choke_target)
        pcall(render.indicator, 120, 220, 120, 255,
            s_format("CHOKE %d/%d", choked or 0, ctgt or 0))
    end

    if flick_ticks > 0 then
        pcall(render.indicator, 255, 90, 90, 255, "FLICK")
    end

    if def_active then
        pcall(render.indicator, 255, 170, 0, 255, "DEFENSIVE " .. def_ticks_left .. "t")
    end

    if C.ind_target and target_name and target_dist then
        pcall(render.indicator, 150, 150, 160, 255,
            s_format("TARGET: %s [%d]", target_name, m_floor(target_dist)))
    end

    if C.rs_hud then
        local s = focus_state
        if not s then
            pcall(render.indicator, 120, 120, 130, 255, "RES: idle")
        elseif s.aa_off then
            pcall(render.indicator, 120, 200, 120, 255, "RES: AA OFF")
        else
            local col = 255
            if s.force_baim_active then col = 170 end
            pcall(render.indicator, 0, col, 255, 255,
                s_format("RES: %s %+d%s M:%d S:%d", s.mode or "?",
                    m_floor((s.last_offset or 0) + 0.5), DEG, s.miss, s.stage or 1))
        end
    end
end)

client.set_event_callback("shutdown", function()
    pcall(aa.reset)
    pcall(plist.reset_all)
    pcall(rage.reset)
    pcall(clantag.reset)
    pcall(sounds.reset_hitsound)
    pcall(sounds.reset_killsound)
    pcall(render.clear)
    pcall(render3d.clear)
    states = {}
    focus_player, focus_state = nil, nil
end)

apply_clantag()
apply_hitsound()
client.log("[never.win] loaded: AA + Defensive + Resolver(Bayes) + Clantag + Hitsound")


-- ================================================================
-- 6. ЭКСПЛОЙТЫ (unsyk): No-spread, DT peek, On-shot AA,
--    Peek AA, Dodge AA, Rage tweaks, телепорты, эффекты
-- ================================================================

local function kbk(h) return h and h:get() or false end

-- цель как игрок (для чтения hp) ---------------------------------
local function target_player()
    local ok, t = pcall(rage.get_target)
    if ok and type(t) == "table" then return t.player end
    if ok and t then return t end
    return nil
end

local function target_hp(default_hp)
    local p = target_player()
    if not p then return default_hp end
    local ok, ti = pcall(entity.get_info, p)
    if ok and type(ti) == "table" then
        local h = tonumber(ti.health)
        if h and h > 0 then return m_min(h, 100) end
    end
    return default_hp
end

-- НЕ DT-оружие (болтовки стреляют одиночными) --------------------
local function dt_weapon()
    local ok, w = pcall(client.get_weapon)
    if not ok or type(w) ~= "table" then return true end
    if w.is_knife or w.is_grenade then return false end
    local n = s_lower(tostring(w.name or "") .. " " .. tostring(w.id or ""))
    if s_find(n, "ssg", 1, true) or s_find(n, "awp", 1, true)
       or s_find(n, "scout", 1, true) then return false end
    return true
end

local function is_sniper_unscoped()
    local ok, w = pcall(client.get_weapon)
    if not ok or type(w) ~= "table" then return false end
    local sniper = w.is_sniper == true
        or (type(w.type) == "string" and s_find(s_lower(w.type), "sniper", 1, true) ~= nil)
    return sniper and w.is_scoped == false
end

--------------------------------------------------------------------
-- NO-SPREAD (unsyk): хитчанс 1%, мин-дмг = половина HP под DT-пару,
-- баим-афтр-мисс вырубается (на no-spread серверах любой выстрел в
-- голову летит ровно, промахи там = не промахи, а резолвер мажет)
--------------------------------------------------------------------
-- весь state part4 живёт в таблице XP (лимит 200 локалов в чанке!)
local XP = {
    ns = { active = false, hc = nil, md = nil, nxt = 0, ba_saved = nil, ba_set = false },
    dtp = { active = false, hc = nil, md = nil },
    rg = { hc = nil, md = nil },
    os_left = 0, peek_active = false, px_flip = 0, px_win = 0, px_had = false, px_hold = nil,
    dg_next = 0, dg_sw_next = 0, dg_sw = 0,
    dg_side = true, dg_l = 58, dg_r = 58, dg_yaw = 0, dg_pitch = -89,
    tp_rec = {}, tp_next = 0, tp_last = {},
    fx = {},
}


local function ns_ba_off(want)
    if want then
        if not XP.ns.ba_set then
            local ok, v = pcall(rage.get_resolver_baim_after_misses)
            XP.ns.ba_saved = (ok and type(v) == "number") and v or nil
        end
        pcall(rage.set_resolver_baim_after_misses, 0)
        XP.ns.ba_set = true
    elseif XP.ns.ba_set then
        if XP.ns.ba_saved then pcall(rage.set_resolver_baim_after_misses, XP.ns.ba_saved) end
        XP.ns.ba_saved, XP.ns.ba_set = nil, false
    end
end

xp_reset = function()
    ns_ba_off(false)
    XP.ns.active, XP.ns.hc, XP.ns.md = false, nil, nil
    XP.dtp.active, XP.dtp.hc, XP.dtp.md = false, nil, nil
    XP.os_left = 0
    XP.px_had, XP.px_hold = false, nil
    XP.dg_next, XP.dg_sw = 0, 0
end

local function ns_tick(now)
    local act = (C.ns_on == true) ~= (kbk(ns_key) == true)
    if act ~= XP.ns.active then
        XP.ns.active, XP.ns.nxt = act, 0
        pcall(client.log, act
            and "[pena] No-spread ON (выключи родной auto stop в меню чита!)"
            or  "[pena] No-spread off")
        if not act then ns_ba_off(false) end
    end
    if not act then XP.ns.hc, XP.ns.md = nil, nil return end

    local hc = C.ns_hc or 1
    XP.ns.hc = hc > 0 and hc or nil

    local md = C.ns_md or 0
    if md <= 0 then
        local hp = target_hp(100)
        md = (C.ns_half and dt_weapon()) and m_ceil(hp / 2) or hp
    end
    XP.ns.md = m_max(1, m_floor(md))

    if now >= XP.ns.nxt then
        XP.ns.nxt = now + 1
        ns_ba_off(C.ns_ba == true)
    end
end

--------------------------------------------------------------------
-- DT PEEK (unsyk / phobia): держишь клавишу -> мин-дмг падает до
-- половины HP цели, хитчанс низкий: первый выстрел выходит в тик
-- появления цели, DT-телепорт доносит пик
--------------------------------------------------------------------

local function dtp_tick()
    local act = (C.dtp_on == true) and (kbk(dtp_key) == true)
    if act ~= XP.dtp.active then
        XP.dtp.active = act
        if act then pcall(client.log, "[pena] DT peek held") end
    end
    if not act then XP.dtp.hc, XP.dtp.md = nil, nil return end

    local hc = C.dtp_hc or 35
    XP.dtp.hc = hc > 0 and hc or nil

    local md = C.dtp_dmg or 0
    if md <= 0 then md = m_ceil(target_hp(100) / 2) end
    XP.dtp.md = m_max(1, m_floor(md))
end

-- высший приоритет: эксплойты > rage tweaks > дефолт
xp_exploit = function()
    if XP.ns.active then return XP.ns.hc, XP.ns.md end
    if XP.dtp.active then return XP.dtp.hc, XP.dtp.md end
    return nil, nil
end

--------------------------------------------------------------------
-- ON-SHOT AA (unsyk): несколько тиков после ВЫСТРЕЛА углы отличаются
-- от реальных -> вражеский резолвер стреляет по устаревшей записи
--------------------------------------------------------------------

local function onshot_tick(tick)
    if not C.os_on or XP.os_left <= 0 then return end
    XP.os_left = XP.os_left - 1
    local m = C.os_mode

    aa.override_body_yaw(true)
    aa.override_inverter(not ds_side_global)

    if m == "Flip desync" then
        aa.override_desync_limits(58, 58)
    elseif m == "Max desync flip" then
        aa.override_desync_limits(86, 86)
    elseif m == "Flip + yaw 180" then
        aa.override_desync_limits(86, 86)
        aa.override_yaw(180, "camera")
        aa.override_yaw_offset(180)
        aa.override_yaw_modifier("Disabled")
    elseif m == "Hide head" then
        aa.override_desync_limits(86, 86)
        aa.override_pitch(0)
    end

    if XP.os_left == 0 and C.os_unch then
        pcall(aa.unchoke)
    end
end

--------------------------------------------------------------------
-- PEEK AA (unsyk): цель появилась у рейджбота (= пик) -> окно, в
-- котором инвертор не флипает (смерти чаще всего 0-1т после флипа)
--------------------------------------------------------------------

local function peek_tick(tick, has_target, manual_dir)
    local mode = C.px_mode
    if mode == "Off" then
        XP.px_had, XP.px_hold = has_target, nil
        return
    end
    if has_target and not XP.px_had and tick >= XP.px_win then
        XP.px_win = tick + (C.px_len or 24)
        XP.px_hold = ds_side_global
        if mode == "Flip then hold" then XP.px_hold = not ds_side_global end
    end
    XP.px_had = has_target

    local active = tick < XP.px_win and XP.px_hold ~= nil and manual_dir == nil
    XP.peek_active = active
    if not active then return end

    if mode == "Randomize" then
        -- пока нас видят: нет стабильного тайминга/угла для чтения
        if tick - (XP.px_flip or 0) >= 2 and m_random() < 0.35 then
            XP.px_hold = not XP.px_hold
            XP.px_flip = tick
        end
        local lim = m_random(40, 86)
        aa.override_desync_limits(lim, lim)
    end
    ds_side_global = XP.px_hold
    aa.override_inverter(XP.px_hold)
    if mode == "Max desync hold" then
        aa.override_desync_limits(86, 86)
    end
end

xp_after_desync = function(tick, now, has_target, manual_dir)
    peek_tick(tick, has_target, manual_dir)
    onshot_tick(tick)
end

--------------------------------------------------------------------
-- DODGE AA (unsyk / phobia): пока есть угроза (цель у рейджбота или
-- живой враг в радиусе) рероллим каждые N мс сторону, размер десинка,
-- рандомный янк; свинги каждые M мс с тик-шифтом. Нет ничего
-- стабильного, что резолвер мог бы выучить
--------------------------------------------------------------------

local function threat(now, has_target)
    if has_target then return true end
    local rng = C.dg_range or 300
    local e, epos, lpos = nearest_enemy_global(now)
    if e and epos and lpos then
        return (epos - lpos).Magnitude <= rng
    end
    return false
end

xp_tick = function(tick, now, has_target)
    local mode = C.dg_mode
    if mode == "Off" then return false end
    if mode == "On threat" and not threat(now, has_target) then
        XP.dg_next = 0 -- при выходе из угрозы сразу реролл при следующем входе
        return false
    end

    -- реролл
    if now >= XP.dg_next then
        local rate = (C.dg_rate or 50) * 0.001
        XP.dg_next = now + rate * (0.6 + m_random() * 0.8)
        XP.dg_side = m_random() < 0.5
        local dmin, dmax = C.dg_min or 30, C.dg_max or 86
        if dmin > dmax then dmin = dmax end
        XP.dg_l = m_random(dmin, dmax)
        XP.dg_r = m_random(dmin, dmax)
        if C.dg_asym then
            local dd = m_random(0, 6)
            if m_random() < 0.5 then XP.dg_l = m_min(86, XP.dg_l + dd)
            else XP.dg_r = m_min(86, XP.dg_r + dd) end
        end
        XP.dg_yaw = (m_random() < 0.5 and -1 or 1) * m_random(0, C.dg_yaw or 30)
        if C.dg_pitch then
            XP.dg_pitch = pick({ -89, 89, 0, -45, 45 })
        end
    end

    -- свинг: ~4 тика макс-десинка на другую сторону + янк + шифт
    local sw = C.dg_swing or 0
    if sw > 0 and now >= XP.dg_sw_next then
        XP.dg_sw_next = now + (sw * 0.001) * (0.4 + m_random() * 1.3)
        XP.dg_sw = now + TICK * 4
        if (C.dg_shift or 0) > 0 then
            pcall(function()
                if rage.force_shift then rage.force_shift(C.dg_shift)
                elseif rage.shift_ticks then rage.shift_ticks(C.dg_shift) end
            end)
        end
    end

    local swinging = now < XP.dg_sw

    aa.override_pitch(C.dg_pitch and XP.dg_pitch or -89)
    aa.override_yaw(180, "camera")
    aa.override_yaw_offset(swinging and (XP.dg_side and -84 or 84) or XP.dg_yaw)
    aa.override_yaw_modifier("Disabled")
    aa.override_body_yaw(true)
    aa.override_inverter(XP.dg_side)
    if swinging then
        aa.override_desync_limits(86, 86)
        aa.override_pitch((tick % 2 == 0) and 89 or -89)
    else
        aa.override_desync_limits(XP.dg_l, XP.dg_r)
    end
    aa.override_fake_lag(true)
    aa.override_fake_lag_limit(m_random(6, 14))
    return true
end

-- урон нам -> мгновенный реролл + свинг через 50 мс (unsyk re-roll when hit)
client.set_event_callback("player_hurt", function(e)
    if not (C.dg_hit and C.dg_mode ~= "Off") then return end
    local ok, lp2 = pcall(entity.get_local_player)
    if not ok or not lp2 then return end
    if e and (e.victim == lp2 or e.target == lp2) then
        XP.dg_next = 0
        XP.dg_sw_next = m_min(XP.dg_sw_next, now_fn() + 0.05)
    end
end)

--------------------------------------------------------------------
-- RAGE TWEAKS (unsyk): условный хитчанс (воздух / анскоп / кроличья
-- цель / в движении) + летальный мин-дмг. 0/off = не трогаем
--------------------------------------------------------------------

xp_rage = function(now)
    local air, ns_, dk, mv = C.rg_air or 0, C.rg_ns or 0, C.rg_dk or 0, C.rg_mv or 0
    local le = C.rg_le
    if air <= 0 and ns_ <= 0 and dk <= 0 and mv <= 0 and not le then
        XP.rg.hc, XP.rg.md = nil, nil
        return nil, nil
    end

    local hc, md = nil, nil

    if le then
        md = m_max(1, m_floor(target_hp(100)))
    end

    local p = target_player()
    local ti = nil
    if p then
        local ok, i2 = pcall(entity.get_info, p)
        if ok then ti = i2 end
    end
    local t_crouch = ti and ti.is_crouching

    if air > 0 then
        local okg, g = pcall(movement.is_grounded)
        if okg and g == false then hc = air end
    end
    if hc == nil and ns_ > 0 and is_sniper_unscoped() then hc = ns_ end
    if hc == nil and dk > 0 and t_crouch then hc = dk end
    if hc == nil and mv > 0 then
        local oks, s2 = pcall(movement.get_speed)
        if oks and s2 and s2 > 5 then hc = mv end
    end

    XP.rg.hc, XP.rg.md = hc, md
    return hc, md
end

--------------------------------------------------------------------
-- ДЕТЕКТОР ТЕЛЕПОРТОВ ВРАГОВ (unsyk): кольцо позиций 0.3с; скачок
-- больше "скорость бега * время" на "Min jump" студа = телепорт.
-- Пишет в консоль и подмешивает смещение резолверу
--------------------------------------------------------------------
local TP_W, TP_KEEP = 0.15, 0.3 -- окно детекта / глубина кольца позиций

local function tp_tick(now)
    if not C.tp_on then return end
    if now < XP.tp_next then return end
    XP.tp_next = now + 0.1 -- 10 Hz достаточно (кольцо само держит окно)

    local okn, list = pcall(entity.get_enemies)
    if not okn or not list then return end

    for i = 1, #list do
        local e = list[i]
        if e then
            local oka, a = pcall(entity.is_alive, e)
            if oka and a then
                local k = key_of_global and key_of_global(e) or tostring(e)
                local okp, pos = pcall(entity.get_player_position, e)
                if okp and pos then
                    local r = XP.tp_rec[k]
                    if not r then
                        r = { ring = {}, n = 0, seen = now, last = nil, rech = nil }
                        XP.tp_rec[k] = r
                    end
                    r.seen = now
                    local ring = r.ring
                    ring[#ring + 1] = { now, pos.X, pos.Z }
                    -- чистим хвост старше KEEP
                    local j = 1
                    while j <= #ring and now - ring[j][1] > TP_KEEP do j = j + 1 end
                    if j > 1 then
                        local n2 = #ring
                        for q = j, n2 do ring[q - j + 1] = ring[q] end
                        for q = n2 - j + 2, n2 do ring[q] = nil end
                    end

                    -- окно за ~0.15с: сдвиг больше скорости бега => телепорт
                    local target_t = now - TP_W
                    local old = nil
                    for q = #ring, 1, -1 do
                        if ring[q][1] <= target_t then old = ring[q] break end
                    end
                    if old then
                        local dt = now - old[1]
                        local dx, dz = pos.X - old[2], pos.Z - old[3]
                        local dist = m_sqrt(dx * dx + dz * dz)
                        local maxv = (C.tp_run or 30) * dt
                        local jump = dist - maxv
                        if jump >= (C.tp_min or 2.5) and dist < 40 then
                            if not r.last or now - r.last > 0.4 then
                                r.last = now
                                r.n = (r.n or 0) + 1
                                if r.prev and now - r.prev < 10 then
                                    r.rech = m_max(0.4, now - r.prev)
                                end
                                r.prev = now
                                XP.tp_last[k] = { t = now, dist = dist, jump = jump }
                                if C.tp_say then
                                    pcall(client.log, s_format("[pena] teleport #%d: %.1f st jump", r.n, jump))
                                end
                            end
                        elseif dist > 40 then
                            -- респавн: сброс кольца
                            r.ring, r.prev = {}, nil
                        end
                    end
                end
            end
        end
    end

    -- уборка мёртвых записей
    for k, r in pairs(XP.tp_rec) do
        if now - r.seen > 10 then XP.tp_rec[k] = nil end
    end
end

-- телепорт был недавно у этого игрока?
tp_recent = function(k, now, window)
    local x = XP.tp_last[k]
    if not x then return nil end
    if now - x.t <= (window or 0.5) then return x end
    return nil
end

--------------------------------------------------------------------
-- КИЛЛ/ХИТ ЭФФЕКТЫ (unsyk): render3d, immediate mode, без аллокаций
--------------------------------------------------------------------
local FX_ACCENT = color(150, 200, 60)

local function fx_spawn(kind, pos)
    if not pos then return end
    XP.fx[#XP.fx + 1] = { kind = kind, pos = pos, t0 = now_fn() }
    if #XP.fx > 16 then table.remove(XP.fx, 1) end
end

local function fx_paint(now)
    for i = #XP.fx, 1, -1 do
        local f = XP.fx[i]
        local age = now - f.t0
        if age > 1.0 then
            XP.fx[i] = XP.fx[#XP.fx]
            XP.fx[#XP.fx] = nil
        else
            local p = age / 1.0
            local pos = f.pos
            if f.kind == "Shockwave" then
                pcall(render3d.ring, pos + Vector3.new(0, 0.2, 0), 1 + p * 6, 0.15,
                    FX_ACCENT, 1 - p, true)
            elseif f.kind == "Ascend" then
                pcall(render3d.sphere, pos + Vector3.new(0, p * 8, 0), 1.2,
                    FX_ACCENT, 1 - p, true)
            elseif f.kind == "Pillar" then
                pcall(render3d.cylinder, CFrame.new(pos + Vector3.new(0, 4, 0)), 0.8, 8,
                    FX_ACCENT, 1 - p, true)
            elseif f.kind == "Ring" then
                pcall(render3d.ring, pos, 0.5 + p * 2, 0.08,
                    color(255, 255, 255), 1 - p, true)
            elseif f.kind == "Spark" then
                pcall(render3d.line, pos, pos + Vector3.new(p * 2, p * 3, 0),
                    FX_ACCENT, 1, 1 - p, true)
                pcall(render3d.line, pos, pos + Vector3.new(-p * 2, p * 3, 0),
                    FX_ACCENT, 1, 1 - p, true)
            end
        end
    end
end

-- хук: событие попадания/килла (совместимо с table и старой сигнатурой)
client.set_event_callback("aim_hit", function(a, b, c)
    local vol = (C.fx_vol or 70) / 100
    if C.fx_snd and C.fx_snd ~= "Off" then
        pcall(sounds.play, C.fx_snd, vol, 1.0)
    end
    local pos = nil
    if type(a) == "table" and a.aim_point then
        pos = a.aim_point
    elseif type(a) == "table" and a.player then
        local okp, p2 = pcall(entity.get_player_position, a.player)
        if okp then pos = p2 end
    end
    if C.fx_hit and C.fx_hit ~= "Off" then fx_spawn(C.fx_hit, pos) end
end)

client.set_event_callback("player_death", function(a, b, c)
    -- определяем нашу жертву: killed_by / victim зависит от сигнатуры
    local ok, lp2 = pcall(entity.get_local_player)
    if not ok or not lp2 then return end
    local victim = nil
    if type(a) == "table" then victim = a.victim or a.player end
    if victim == nil and type(b) == "table" then victim = b.victim end
    if victim == nil then return end
    local killer = nil
    if type(a) == "table" then killer = a.killer or a.attacker end
    if killer == nil and type(b) == "table" then killer = b.killer end
    if killer ~= lp2 then return end

    local vol = (C.fx_vol or 70) / 100
    if C.fx_ksnd and C.fx_ksnd ~= "Off" then
        pcall(sounds.play, C.fx_ksnd, vol, 1.0)
    end
    if C.fx_kill and C.fx_kill ~= "Off" then
        local okp, pos = pcall(entity.get_player_position, victim)
        if okp and pos then fx_spawn(C.fx_kill, pos) end
    end
end)

--------------------------------------------------------------------
-- Интеграция: on-shot запускается из aim_fire part2/part3,
-- но aim_fire в part2 уже есть; вешаем отдельный колбек
--------------------------------------------------------------------
client.set_event_callback("aim_fire", function()
    if C.os_on then
        XP.os_left = C.os_len or 4
    end
end)

--------------------------------------------------------------------
-- 7. Встраивание в главный тик
--------------------------------------------------------------------
-- мин-дмг/хитчанс: эксплойты (NS/DTP) > rage tweaks > базовый резолвер
local function exploit_or_rage(now)
    local hc, md = xp_exploit(now)
    if hc == nil and md == nil then
        hc, md = xp_rage(now)
    end
    return hc, md
end

xp_apply_damage = function(now)
    -- вызывается из resolver_tick ПОСЛЕ его базовой логики md
    local hc, md = exploit_or_rage(now)
    if md ~= nil then set_min_global(md) end
    if hc ~= nil then set_hc_global(hc) end
end

xp_tick_all = function(now)
    ns_tick(now)
    dtp_tick()
    tp_tick(now)
end

xp_paint = function(now)
    if (C.fx_kill and C.fx_kill ~= "Off") or (C.fx_hit and C.fx_hit ~= "Off") then
        fx_paint(now)
    end
end

