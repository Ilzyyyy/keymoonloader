script_name("AutoFishAI")
script_author("Claude")
script_version("4.0")

require "lib.moonloader"
local sampev = require "lib.samp.events"
local memory = require "memory"
local bit    = require "bit"
local effil  = nil                   -- baru dimuat saat AI dipakai (biar tidak crash saat load)

-- ===== SETTING =====
local CMD_NAME      = "fauto"        -- command on/off
local SPECIAL_H     = 3              -- kode tombol H di data sync SA-MP (1=Y, 2=N, 3=H)
local TD_ID         = 2040           -- id textdraw (0-2047)
local TD_X          = 577            -- posisi textdraw (di atas bar darah)
local TD_Y          = 38
local WAIT_START    = 6              -- detik tunggu balasan server setelah kirim /fish
local WAIT_BITE     = 90             -- detik tunggu ikan makan umpan (server bilang +-1 menit)
local WAIT_CATCH    = 6              -- detik tunggu notif hasil setelah tekan H
local DELAY_NEXT    = 2.5            -- jeda sebelum /fish berikutnya setelah dapat hasil
local MAX_BUSY      = 3              -- "Anda sedang memancing" beruntun sebanyak ini -> /cancelfish lalu ulang

-- ===== LISENSI =====
local LICENSE_URL    = "https://GANTI-INI.vercel.app/api/verify"   -- ganti pakai domain web lu
local KEY_CMD        = "fkey"        -- /fkey KEY untuk aktivasi, /fkey untuk cek sisa waktu
local CHECK_EVERY    = 300           -- cek ulang key ke server (detik)
local MAX_NET_FAIL   = 3             -- server tidak bisa dihubungi sebanyak ini beruntun -> mati

-- ===== AI =====
local USE_AI         = true
local GROQ_API_KEY   = ""
local GEMINI_API_KEY = ""
local GROQ_MODEL     = "openai/gpt-oss-120b"
local GEMINI_MODEL   = "gemini-2.5-flash"
local AI_COOLDOWN    = 1.5           -- jeda minimal antar request AI (detik)
local STUCK_LIMIT    = 2             -- gagal/timeout beruntun -> AI diminta analisa
local HARD_STUCK     = 5             -- gagal beruntun -> stop paksa (kalau AI gak ada / gak jawab)
-- ===================

-- notif yang PASTI berarti harus stop (huruf kecil semua). Tambah sendiri kalau perlu.
local INSTANT_STOP = {
    "tidak cukup energy", "tidak cukup energi", "energy anda tidak cukup", "energi anda tidak cukup",
    "kehabisan energi", "kehabisan energy", "energi anda habis", "energy anda habis",
    "tidak memiliki umpan", "tidak punya umpan", "tidak ada umpan", "umpan anda habis",
    "tidak memiliki pancingan", "tidak punya pancingan", "tas penuh", "inventory penuh", "inventory anda penuh",
}

-- kalau pesan mengandung "energ" + salah satu kata ini -> stop instan
local ENERGY_BAD = { "tidak", "kurang", "habis", "lelah", "rendah", "not enough", "low" }

-- karakter MASIH memancing (bukan alasan stop, cukup tunggu lagi)
local ALREADY_FISHING = { "sedang memancing", "masih memancing", "already fishing" }

-- tanda satu putaran mancing selesai (dapat ikan / sampah / ikan lepas)
local ROUND_END = { "anda mendapatkan", "ikan lepas", "ikan kabur", "terlepas", "you got" }

-- pesan yang tidak perlu dikirim ke AI sama sekali
local IGNORE = { "unknown command", "sedang memancing", "/cancelfish", "/myfish" }

-- kata pemicu: pesan yang mengandung ini dikirim ke AI
local SUSPECT_WORDS = {
    "tidak", "gagal", "kurang", "habis", "penuh", "dilarang", "energ", "umpan", "pancing",
    "admin", "jail", "afk", "warning", "kick", "banned", "cannot", "can't", "not enough",
    "belum", "harus", "butuh", "perlu", "lelah", "lapar", "haus", "capek", "batas", "limit",
    "maksimal", "berat", "salah", "error", "silakan", "gunakan", "tunggu", "cooldown",
}

local SYSTEM_PROMPT = [[Kamu adalah otak dari bot auto-fishing di server GTA SAMP roleplay berbahasa Indonesia.
Bot ini terus mengirim /fish dan menekan tombol H saat ikan memakan umpan.
Kamu akan diberi pesan-pesan terbaru dari server (chat, gametext, textdraw, atau dialog). Putuskan apakah bot HARUS BERHENTI atau BOLEH LANJUT.

HARUS BERHENTI (STOP) kalau bot tidak bisa/tidak seharusnya lanjut memancing, contoh: energi tidak cukup/habis, lapar/haus parah,
umpan habis, tidak punya pancingan, tas/inventory penuh, tidak boleh memancing di lokasi ini, kena jail/mati/dibekukan,
peringatan admin, pengecekan anti-AFK/anti-cheat, di-kick/ban, atau pesan lain yang jelas menunjukkan memancing tidak bisa berjalan.

BOLEH LANJUT (CONTINUE) kalau pesan hanya notif mancing normal, obrolan pemain lain, atau hal yang tidak berkaitan dengan memancing.
PENTING: "Anda sedang memancing" / "sudah memancing" artinya karakter MASIH memancing dan bot cukup menunggu -> itu CONTINUE, BUKAN STOP.
"Unknown Command", mendapatkan ikan, mendapatkan sampah, atau ikan lepas juga CONTINUE.

Jawab HANYA satu baris dengan format:
STOP|alasan singkat dalam bahasa Indonesia
atau
CONTINUE|]]

local active = false
local state = "idle"                 -- idle | starting | waiting | pulling | cooldown
local stateTime = os.clock()

local failStreak = 0
local busyCount = 0                  -- berapa kali beruntun server bilang "sedang memancing"
local recent = {}                    -- pesan terakhir dari server
local aiBusy = false
local lastAi = 0
local pending = nil                  -- antrean: {trigger=, latest=}
local asked = {}                     -- cache pesan yang sudah ditanyakan ke AI

local function setState(s)
    state = s
    stateTime = os.clock()
end

local function safe(fn, ...)
    pcall(fn, ...)
end

local function chat(text)
    sampAddChatMessage("{33FF66}[AutoFish]{FFFFFF} " .. text, -1)
end

local function containsAny(text, list)
    for _, w in ipairs(list) do
        if text:find(w, 1, true) then return true end
    end
    return false
end

local function aiEnabled()
    return USE_AI and (GROQ_API_KEY ~= "" or GEMINI_API_KEY ~= "")
end

-- ===== TEXTDRAW STATUS =====
local function tdShow()
    safe(sampTextdrawCreate, TD_ID, "AUTO FISH: ON", TD_X, TD_Y)
    safe(sampTextdrawSetLetterSizeAndColor, TD_ID, 0.30, 1.2, 0xFF33FF66)
    safe(sampTextdrawSetStyle, TD_ID, 2)
    safe(sampTextdrawSetAlign, TD_ID, 2)
    safe(sampTextdrawSetOutlineColor, TD_ID, 1, 0xFF000000)
    safe(sampTextdrawSetProportional, TD_ID, true)
end

local function tdHide()
    safe(sampTextdrawDelete, TD_ID)
end

-- ===== TEKAN H LEWAT DATA SYNC (tidak lewat keyboard, jadi tidak masuk chatbox) =====
local holdH = false

local function applyH(data)
    if not holdH then return end
    local ok = pcall(function() data.specialKey = SPECIAL_H end)
    if not ok then
        -- SAMP.Lua versi lama: special key ada di 2 bit teratas byte weapon
        pcall(function() data.weapon = bit.bor(bit.band(data.weapon, 0x3F), SPECIAL_H * 64) end)
    end
end

function sampev.onSendPlayerSync(data)
    applyH(data)
end

function sampev.onSendVehicleSync(data)
    applyH(data)
end

local function forceSync()
    if not isCharInAnyCar(PLAYER_PED) then pcall(sampForceOnfootSync) end
end

local function pressH()
    lua_thread.create(function()
        wait(math.random(150, 350))
        if not active then return end
        holdH = true
        for _ = 1, 3 do
            forceSync()
            wait(60)
        end
        holdH = false
        forceSync()                  -- kirim status "H dilepas"
    end)
end

-- ===== JALAN DI LATAR BELAKANG (game tidak pause saat alt+tab) =====
local bgBackup = nil
local BG_PATCH = {
    { addr = 7634870, size = 1, value = 1 },
    { addr = 7635034, size = 1, value = 1 },
    { addr = 7623723, size = 8, value = 0x90 },
    { addr = 5499528, size = 6, value = 0x90 },
}

local function setBackground(on)
    if on and not bgBackup then
        bgBackup = {}
        for _, p in ipairs(BG_PATCH) do
            for i = 0, p.size - 1 do
                local a = p.addr + i
                bgBackup[a] = memory.getuint8(a, true)
                memory.setuint8(a, p.value, true)
            end
        end
    elseif not on and bgBackup then
        for a, v in pairs(bgBackup) do memory.setuint8(a, v, true) end
        bgBackup = nil
    end
end

local function stopAuto(reason)
    if not active then return end
    active = false
    pending = nil
    setState("idle")
    holdH = false
    setBackground(false)
    tdHide()
    chat("Auto fish {FF3333}OFF{FFFFFF} otomatis. Alasan: {FFFF00}" .. (reason or "-"))
end

local function toggle()
    active = not active
    if active then
        setState("idle")
        failStreak = 0
        busyCount = 0
        recent = {}
        asked = {}
        pending = nil
        tdShow()
        setBackground(true)
        chat("Auto fish {33FF66}ON")
    else
        pending = nil
        holdH = false
        setBackground(false)
        tdHide()
        chat("Auto fish {FF3333}OFF")
    end
end

-- ===== HTTP (di thread terpisah supaya game tidak lag) =====
local function httpPost(url, headers, body, cb)
    if not effil then
        local okLib, lib = pcall(require, "effil")
        if not okLib then return cb(nil, "effil tidak ada") end
        effil = lib
    end
    local runner = effil.thread(function(url, headers, body)
        local okReq, requests = pcall(require, "requests")
        if not okReq then return nil, "lib requests tidak ada" end
        local ok, resp = pcall(requests.request, "POST", url, { headers = headers, data = body })
        if not ok then return nil, tostring(resp) end
        return resp.text, resp.status_code
    end)
    local th = runner(url, headers, body)
    lua_thread.create(function()
        local t0 = os.clock()
        while true do
            wait(50)
            local st = th:status()
            if st == "completed" then
                local text, code = th:get()
                cb(text, code)
                return
            elseif st == "failed" or st == "canceled" then
                cb(nil, "thread gagal")
                return
            elseif os.clock() - t0 > 15 then
                pcall(function() th:cancel() end)
                cb(nil, "timeout")
                return
            end
        end
    end)
end

-- ===== LISENSI KEY =====
local ffi = require "ffi"
pcall(ffi.cdef, [[
    int __stdcall GetVolumeInformationA(const char* root, char* name, unsigned long nameSize,
        unsigned long* serial, unsigned long* maxLen, unsigned long* flags, char* fs, unsigned long fsSize);
    int __stdcall GetComputerNameA(char* buffer, unsigned long* size);
]])

local lic = { valid = false, role = "-", deadline = 0, lastCheck = 0, netFail = 0, busy = false }
local licKey = ""

local function deviceInfo()
    local serial = ffi.new("unsigned long[1]", 0)
    ffi.C.GetVolumeInformationA("C:\\", nil, 0, serial, nil, nil, nil, 0)
    local name = ffi.new("char[256]")
    local size = ffi.new("unsigned long[1]", 256)
    ffi.C.GetComputerNameA(name, size)
    local pc = ffi.string(name)
    return string.format("%08X", tonumber(serial[0])) .. "-" .. pc, pc
end

local function keyPath()
    return getWorkingDirectory() .. "\\autofish_key.txt"
end

local function loadKey()
    local f = io.open(keyPath(), "r")
    if not f then return "" end
    local k = f:read("*l") or ""
    f:close()
    return (k:gsub("%s", ""))
end

local function saveKey(k)
    local f = io.open(keyPath(), "w")
    if not f then return chat("{FF3333}Gagal menyimpan key ke file.") end
    f:write(k)
    f:close()
end

local function remainingText()
    local s = math.max(0, math.floor(lic.deadline - os.clock()))
    return string.format("%d hari %d jam %d menit",
        math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60))
end

local function revoke(reason)
    lic.valid = false
    if active then stopAuto(reason) else chat("{FF3333}" .. reason) end
end

-- cb(true) kalau key sah
local function verifyKey(cb)
    if lic.busy then return end
    if licKey == "" then
        chat("Belum ada key. Ketik {FFFF00}/" .. KEY_CMD .. " KEY_KAMU")
        return
    end
    lic.busy = true
    lic.lastCheck = os.clock()
    local usedKey = licKey
    local id, pc = deviceInfo()
    httpPost(LICENSE_URL, { ["Content-Type"] = "application/json" },
        encodeJson({ key = usedKey, device_id = id, device_name = pc }),
        function(text, code)
            lic.busy = false
            local ok, data = false, nil
            if text then ok, data = pcall(decodeJson, text) end
            if not ok or type(data) ~= "table" or type(data.ok) ~= "boolean" then
                -- gangguan jaringan/server: key yang sudah sah diberi toleransi
                lic.netFail = lic.netFail + 1
                if lic.valid and lic.netFail >= MAX_NET_FAIL then
                    revoke("server lisensi tidak bisa dihubungi")
                elseif not lic.valid then
                    chat("{FF3333}Gagal cek key: " .. tostring(code))
                end
            elseif data.ok then
                lic.netFail = 0
                lic.valid = true
                lic.role = tostring(data.role)
                lic.deadline = os.clock() + (tonumber(data.remaining) or 0)
            else
                lic.netFail = 0
                revoke(tostring(data.message))
            end
            if cb then cb(lic.valid) end
        end)
end

local function showLicense()
    chat("Key {33FF66}aktif{FFFFFF} | Role: {FFFF00}" .. lic.role .. "{FFFFFF} | Sisa: {FFFF00}" .. remainingText())
end

local function onFauto()
    if active then return toggle() end
    if lic.valid and os.clock() < lic.deadline then return toggle() end
    chat("Mengecek key...")
    verifyKey(function(valid)
        if valid and not active then
            showLicense()
            toggle()
        end
    end)
end

local function onKeyCommand(arg)
    arg = tostring(arg or ""):gsub("%s", ""):upper()
    if lic.busy then return chat("Masih mengecek, tunggu sebentar.") end
    if arg ~= "" then
        if active then toggle() end
        licKey = arg
        lic.valid = false
        saveKey(arg)
    end
    verifyKey(function(valid)
        if valid then showLicense() end
    end)
end

-- dipanggil terus dari main loop
local function licenseTick()
    if not lic.valid then return end
    if os.clock() >= lic.deadline then
        revoke("key sudah expired")
    elseif os.clock() - lic.lastCheck >= CHECK_EVERY then
        verifyKey()
    end
end

local function askGroq(prompt, cb)
    local payload = {
        model = GROQ_MODEL,
        messages = {
            { role = "system", content = SYSTEM_PROMPT },
            { role = "user",   content = prompt },
        },
        temperature = 0,
        max_completion_tokens = 800,
    }
    if GROQ_MODEL:find("gpt%-oss") then payload.reasoning_effort = "low" end
    httpPost("https://api.groq.com/openai/v1/chat/completions",
        { ["Authorization"] = "Bearer " .. GROQ_API_KEY, ["Content-Type"] = "application/json" },
        encodeJson(payload),
        function(text, code)
            if not text then return cb(nil) end
            local ok, data = pcall(decodeJson, text)
            if not ok or type(data) ~= "table" then return cb(nil) end
            local out = data.choices and data.choices[1] and data.choices[1].message
                and data.choices[1].message.content
            if type(out) == "string" and #out > 0 then cb(out) else cb(nil) end
        end)
end

local function askGemini(prompt, cb)
    local payload = {
        systemInstruction = { parts = { { text = SYSTEM_PROMPT } } },
        contents = { { role = "user", parts = { { text = prompt } } } },
        generationConfig = { temperature = 0, maxOutputTokens = 200, thinkingConfig = { thinkingBudget = 0 } },
    }
    httpPost("https://generativelanguage.googleapis.com/v1beta/models/" .. GEMINI_MODEL
            .. ":generateContent?key=" .. GEMINI_API_KEY,
        { ["Content-Type"] = "application/json" },
        encodeJson(payload),
        function(text, code)
            if not text then return cb(nil) end
            local ok, data = pcall(decodeJson, text)
            if not ok or type(data) ~= "table" then return cb(nil) end
            local c = data.candidates and data.candidates[1]
            local out = c and c.content and c.content.parts and c.content.parts[1] and c.content.parts[1].text
            if type(out) == "string" and #out > 0 then cb(out) else cb(nil) end
        end)
end

local function askAI(prompt, cb)
    local function tryGemini()
        if GEMINI_API_KEY ~= "" then askGemini(prompt, cb) else cb(nil) end
    end
    if GROQ_API_KEY ~= "" then
        askGroq(prompt, function(out)
            if out then cb(out) else tryGemini() end
        end)
    else
        tryGemini()
    end
end

-- minta AI memutuskan stop/lanjut. Kalau AI sedang sibuk, masuk antrean (tidak dibuang).
local function consultAI(trigger, latest)
    if not aiEnabled() then return end
    if aiBusy or os.clock() - lastAi < AI_COOLDOWN then
        pending = { trigger = trigger, latest = latest }
        return
    end
    aiBusy = true
    lastAi = os.clock()

    local lines = {}
    for i, m in ipairs(recent) do lines[#lines + 1] = i .. ". " .. m end
    local prompt = "Pemicu: " .. trigger .. "\n"
        .. "Status bot: " .. state .. ", gagal beruntun: " .. failStreak .. "\n"
        .. (latest and ("Pesan terbaru yang dicurigai: " .. latest .. "\n") or "")
        .. "Pesan terakhir dari server:\n" .. table.concat(lines, "\n")

    askAI(prompt, function(out)
        aiBusy = false
        if not active or not out then return end
        local verdict, reason = out:match("^%s*(%a+)%s*|?%s*(.-)%s*$")
        verdict = verdict and verdict:upper() or ""
        reason = reason or ""
        -- pengaman: kalau alasan AI ternyata cuma "sedang/sudah memancing", abaikan
        local lowReason = reason:lower()
        if lowReason:find("sedang memancing", 1, true) or lowReason:find("sudah memancing", 1, true)
            or lowReason:find("sudah sedang", 1, true) then
            return
        end
        if verdict == "STOP" then
            stopAuto("AI: " .. ((reason ~= "") and reason or "tidak bisa lanjut memancing"))
        end
    end)
end

-- ===== BACA PESAN SERVER (chat, gametext, textdraw, dialog) =====
local function clean(text)
    text = tostring(text or "")
    text = text:gsub("{%x%x%x%x%x%x}", ""):gsub("~.-~", " "):gsub("%s+", " ")
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function cancelAndRestart()
    busyCount = 0
    setState("cooldown")             -- habis cooldown -> /fish lagi
    lua_thread.create(function()
        wait(500)
        sampSendChat("/cancelfish")
    end)
    chat("Pancingan nyangkut, kirim {FFFF00}/cancelfish{FFFFFF} lalu mulai ulang.")
end

local function handleText(source, raw)
    if not active then return end
    local msg = clean(raw)
    if #msg < 3 then return end
    local low = msg:lower()
    local isChat = (source == "chat")

    -- obrolan pemain lain diabaikan
    if isChat and low:find(" says:", 1, true) then return end

    -- notif mancing normal (dari chat)
    if isChat then
        if containsAny(low, ALREADY_FISHING) then
            -- karakter masih memancing -> tunggu lagi, JANGAN stop
            busyCount = busyCount + 1
            if busyCount >= MAX_BUSY then
                cancelAndRestart()
            else
                setState("waiting")
            end
            return
        elseif low:find("mulai memancing", 1, true) then
            busyCount = 0
            setState("waiting")
            return
        elseif low:find("eating the bait", 1, true) then
            if state ~= "pulling" then
                setState("pulling")
                pressH()
            end
            return
        elseif containsAny(low, ROUND_END) and (low:find("[fish]", 1, true) or state == "pulling") then
            failStreak = 0
            busyCount = 0
            setState("cooldown")
            return
        end
        if containsAny(low, IGNORE) then return end
    end

    local energyBad = low:find("energ", 1, true) and containsAny(low, ENERGY_BAD)
    local suspect = containsAny(low, SUSPECT_WORDS)

    -- simpan untuk konteks AI (chat semua; sumber lain hanya yang mencurigakan, biar HUD tidak membanjiri)
    if isChat or suspect then
        recent[#recent + 1] = ((isChat and "") or ("[" .. source .. "] ")) .. msg:sub(1, 160)
        if #recent > 10 then table.remove(recent, 1) end
    end

    -- 1) stop instan tanpa AI
    if containsAny(low, INSTANT_STOP) or energyBad then
        stopAuto(msg:sub(1, 80))
        return
    end

    if asked[msg] then return end

    -- 2) balasan server setelah /fish (pesan [ERROR]/[FISH] atau mencurigakan) -> tanya AI
    if isChat and state == "starting"
        and (low:find("^%[error%]") or low:find("^%[fish%]") or suspect) then
        asked[msg] = true
        consultAI("balasan server setelah /fish bukan notif mulai memancing", msg:sub(1, 160))
        return
    end

    -- 3) pesan mencurigakan dari sumber mana pun -> tanya AI
    if suspect then
        asked[msg] = true
        consultAI("pesan " .. source .. " mencurigakan", msg:sub(1, 160))
    end
end

function sampev.onServerMessage(color, text)
    handleText("chat", text)
end

function sampev.onDisplayGameText(style, time, text)
    handleText("gametext", text)
end

function sampev.onShowTextDraw(id, data)
    if data and data.text then handleText("textdraw", data.text) end
end

function sampev.onTextDrawSetString(id, text)
    handleText("textdraw", text)
end

function sampev.onShowDialog(id, style, title, button1, button2, text)
    handleText("dialog", tostring(title or "") .. " " .. tostring(text or ""))
end

-- ===== LOOP BOT =====
local function tick()
    -- selama AI sedang memutuskan, bot menahan diri (tidak spam /fish)
    if aiBusy or pending then
        stateTime = os.clock()
        return
    end

    local t = os.clock() - stateTime
    local timedOut = false

    if state == "idle" then
        sampSendChat("/fish")
        setState("starting")
    elseif state == "starting" then
        if t > WAIT_START then timedOut = true end
    elseif state == "waiting" then
        -- ikan lama tidak makan: coba /fish lagi. Kalau server bilang "sedang memancing",
        -- bot balik menunggu (bukan dihitung gagal, bukan alasan stop).
        if t > WAIT_BITE then setState("idle") end
    elseif state == "pulling" then
        if t > WAIT_CATCH then timedOut = true end
    elseif state == "cooldown" then
        if t > DELAY_NEXT then setState("idle") end
    end

    if timedOut then
        setState("idle")
        failStreak = failStreak + 1
        if failStreak >= HARD_STUCK then
            stopAuto("macet " .. failStreak .. "x berturut-turut tanpa hasil")
        elseif failStreak >= STUCK_LIMIT then
            consultAI("bot macet " .. failStreak .. "x berturut-turut", nil)
        end
    end
end

function main()
    while not isSampAvailable() do wait(100) end
    sampRegisterChatCommand(CMD_NAME, onFauto)
    sampRegisterChatCommand(KEY_CMD, onKeyCommand)
    licKey = loadKey()
    chat("Loaded. Ketik {FFFF00}/" .. CMD_NAME .. "{FFFFFF} untuk on/off."
        .. (aiEnabled() and " {33FF66}AI aktif." or " {FF9933}AI nonaktif (USE_AI false / API key kosong)."))

    while true do
        wait(100)
        licenseTick()
        if active then
            -- kirim antrean AI begitu AI siap
            if pending and not aiBusy and os.clock() - lastAi >= AI_COOLDOWN then
                local p = pending
                pending = nil
                consultAI(p.trigger, p.latest)
            end
            tick()
        end
    end
end

function onScriptTerminate(scr, quitGame)
    if scr == thisScript() then
        if not quitGame then setBackground(false) end
        tdHide()
    end
end
