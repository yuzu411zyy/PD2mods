--[[
	HUD Numbers —— 血量 / 护甲数字 + 图标（适配 VanillaHUD Plus 香草 HUD）

	2026-12-04 清理版：
	  · 去掉低血量闪烁（主人要求删掉，原来那版也不稳）
	  · 所有对面板的调用统一走 _call()：真面板正常用，不是面板的字段
	    只会被试一次、记进黑名单，之后直接跳过 —— 不会再每帧刷日志

	位置参数：
	  RING_DY  整块相对圆环中心的上下偏移（负数往上）
	  RING_GAP 数字块离圆环左边的距离（负数往右贴近）
]]

if HUDNumbers_Loaded then
	return
end
HUDNumbers_Loaded = true

local HP_TAG  = "hudnum_hp"
local AP_TAG  = "hudnum_ap"
local HP_ICON = "hudnum_hp_icon"
local AP_ICON = "hudnum_ap_icon"

local HP_ICON_TEX = "guis/textures/hudnum/hp"
local AP_ICON_TEX = "guis/textures/hudnum/ap"

local FONT = "fonts/font_large_mf"

local HP_SIZE   = 24
local AP_SIZE   = 20
local ICON_SIZE = 26
local ROW_GAP   = 30
local ICON_TEXT_GAP = 5

local SCALE = 10

local RING_GAP = -47
local RING_DY  = -25

local POS_X_RATIO = 0.055
local POS_Y_RATIO = 0.78

local INNER_DX = 6
local INNER_DY = 4

local HP_COLOR     = Color(1, 1, 1)
local HP_LOW_COLOR = Color(1, 0.3, 0.3)
local AP_COLOR     = Color(0.6, 0.85, 1)

local function _log(msg)
	if log then
		log("[HUDNumbers] " .. tostring(msg))
	end
end

-- 黑名单：试过发现不是面板的对象，只报一次错就记住，之后不再碰。
-- 引擎会把 pcall 里捕获的错误也写进日志，所以这个缓存很关键。
local _bad = setmetatable({}, { __mode = "k" })

local function _call(obj, name, a, b)
	if obj == nil or _bad[obj] then
		return nil
	end
	local ok, v = pcall(function()
		local fn = obj[name]
		if fn == nil then
			return nil
		end
		return fn(obj, a, b)
	end)
	if not ok then
		_bad[obj] = true
		return nil
	end
	return v
end

-- 面板上的字段（不是方法调用），取不到就当没有
local function _field(obj, name)
	if obj == nil or _bad[obj] then
		return nil
	end
	local ok, v = pcall(function()
		return obj[name]
	end)
	if not ok then
		_bad[obj] = true
		return nil
	end
	return v
end

local function _get_damage()
	if not managers.player then
		return nil
	end
	local unit = _call(managers.player, "player_unit")
	if not unit or not alive(unit) then
		return nil
	end
	if type(_field(unit, "character_damage")) ~= "function" then
		return nil
	end
	return _call(unit, "character_damage")
end

-- HUD 现在显示着吗（开菜单/暂停时 PD2 会把 teammate 面板藏起来）
local function _hud_visible()
	local hud = managers.hud
	if not hud or not hud._teammate_panels then
		return true
	end
	local tm = hud._teammate_panels[hud.PLAYER_PANEL or 1]
	if not tm then
		return true
	end
	local v = _call(tm._panel, "visible")
	if v == nil then
		return true
	end
	return v
end

local RADIAL_NAMES = { "health_radial", "radial_health", "health_bg" }

local function _child_of(panel, name)
	return _call(panel, "child", name)
end

local function _player_teammate_panel()
	local hud = managers.hud
	if not hud or not hud._teammate_panels then
		return nil
	end
	local tm = hud._teammate_panels[hud.PLAYER_PANEL or 1]
	if not tm then
		return nil
	end
	-- _panel 优先；有些版本只有 _hud_panel，用它兜底（它要是坏对象，
	-- _call 会试一次然后拉黑，不会每帧报错）
	local panel = tm._panel
	if panel == nil then
		panel = tm._hud_panel
	end
	if panel == nil then
		return nil
	end
	return panel
end

-- 递归往下找子控件（CustomHUD 的 health_radial 藏在子组件里）
local function _deep_find(panel, name, depth)
	if panel == nil or depth > 4 then
		return nil
	end
	local c = _child_of(panel, name)
	if c then
		return c
	end
	local kids = _call(panel, "children")
	if type(kids) == "table" then
		for _, k in pairs(kids) do
			local found = _deep_find(k, name, depth + 1)
			if found then
				return found
			end
		end
	end
	return nil
end

-- 血量圆环（香草 HUD 的 radial_health / CustomHUD 的 health_radial）
local function _find_ring()
	local root = _player_teammate_panel()
	if not root then
		return nil
	end
	local pp = _child_of(root, "player")
	if pp then
		local rp = _child_of(pp, "radial_health_panel")
		if rp then
			return _child_of(rp, "radial_health") or rp
		end
	end
	for _, n in ipairs(RADIAL_NAMES) do
		local b = _deep_find(root, n, 0) or (pp and _deep_find(pp, n, 0))
		if b then
			return b
		end
	end
	return nil
end

-- 累加 left/top 得到相对最顶层的绝对坐标
local function _abs_xy(panel)
	local x, y = 0, 0
	if panel == nil then
		return x, y
	end
	local node = panel
	for _ = 1, 8 do
		local l = _call(node, "left")
		local t = _call(node, "top")
		if l then x = x + l end
		if t then y = y + t end
		local up = _call(node, "parent")
		if up == nil then
			break
		end
		node = up
	end
	return x, y
end

-- 找挂载面板：优先 HUD 根（越大约好）
local function _find_host()
	local hud = managers.hud
	if not hud then
		return nil, "no hud"
	end

	local seeds = {
		hud._unit_health_panel,
		hud._unit_bar,
		hud._unit_bar_bg,
		hud._unit_health_text
	}
	for _, seed in ipairs(seeds) do
		if seed ~= nil then
			local node = seed
			for _ = 1, 4 do
				local up = _call(node, "parent")
				if up == nil then
					break
				end
				node = up
				local w = _call(node, "w")
				if w and w > 800 then
					return node, "hud_root"
				end
			end
		end
	end

	local tm_panel = _player_teammate_panel()
	if tm_panel then
		return tm_panel, "fallback/teammate_panel"
	end

	return nil, "no anchor"
end

local _icon_warned = false

local function _try_icon(host, name, texture)
	local b = _child_of(host, name)
	if b then
		return b
	end
	local bmp = _call(host, "bitmap", {
		name = name,
		texture = texture,
		w = ICON_SIZE,
		h = ICON_SIZE,
		alpha = 1,
		layer = 300
	})
	if bmp then
		return bmp
	end
	if not _icon_warned then
		_icon_warned = true
		_log("图标创建失败 " .. tostring(texture))
	end
	return nil
end

local function _ensure_text(host, name, size, color)
	local t = _child_of(host, name)
	if t then
		return t
	end
	return _call(host, "text", {
		name = name,
		text = "",
		color = color,
		blend_mode = "normal",
		layer = 301,
		w = size * 4,
		h = size + 4,
		align = "left",
		vertical = "center",
		font = FONT,
		font_size = size
	})
end


local _last_hp = -1
local _last_ap = -1
local _diag = 0
local _els = {}

local function _refresh()
	local host, level = _find_host()
	if not host then
		return
	end

	local hp_icon = _try_icon(host, HP_ICON, HP_ICON_TEX)
	local ap_icon = _try_icon(host, AP_ICON, AP_ICON_TEX)
	local hp_text = _ensure_text(host, HP_TAG, HP_SIZE, HP_COLOR)
	local ap_text = _ensure_text(host, AP_TAG, AP_SIZE, AP_COLOR)
	if not hp_text or not ap_text then
		return
	end

	-- 记下所有元素，暂停时好跟着 HUD 一起隐藏
	_els = {}
	if hp_icon then
		_els[#_els + 1] = hp_icon
	end
	if ap_icon then
		_els[#_els + 1] = ap_icon
	end
	_els[#_els + 1] = hp_text
	_els[#_els + 1] = ap_text

	-- 跟着 HUD 的显示状态走（暂停/开菜单时一起藏起来）
	local vis = _hud_visible()
	for _, e in ipairs(_els) do
		_call(e, "set_visible", vis)
	end

	local block_w = ICON_SIZE + ICON_TEXT_GAP + HP_SIZE * 3

	local base_x, base_y
	local ring = _find_ring()
	if ring then
		local rx, ry = _abs_xy(ring)
		local rh = _call(ring, "h") or 60
		base_x = rx - block_w - RING_GAP
		base_y = ry + rh * 0.5 + RING_DY
	elseif level == "hud_root" then
		local hw = _call(host, "w") or 1920
		local hh = _call(host, "h") or 1080
		base_x = hw * POS_X_RATIO
		base_y = hh * POS_Y_RATIO
	else
		base_x = INNER_DX
		base_y = INNER_DY
	end

	if hp_icon then
		_call(hp_icon, "set_position", base_x, base_y)
	end
	_call(hp_text, "set_position", base_x + ICON_SIZE + ICON_TEXT_GAP, base_y - 2)

	if ap_icon then
		_call(ap_icon, "set_position", base_x, base_y + ROW_GAP)
	end
	_call(ap_text, "set_position", base_x + ICON_SIZE + ICON_TEXT_GAP, base_y + ROW_GAP + 1)

	local dmg = _get_damage()
	if not dmg then
		_call(hp_text, "set_text", "")
		_call(ap_text, "set_text", "")
		_last_hp = -1
		_last_ap = -1
		return
	end

	local hp = math.floor((_call(dmg, "get_real_health") or 0) * SCALE + 0.5)
	local ap = math.floor((_call(dmg, "get_real_armor") or 0) * SCALE + 0.5)

	if hp ~= _last_hp then
		_last_hp = hp
		_call(hp_text, "set_text", tostring(hp))
		_call(hp_text, "set_color", hp <= 60 and HP_LOW_COLOR or HP_COLOR)

		if _diag < 3 then
			_diag = _diag + 1
			_log(string.format("level=%s ring=%s place=(%s,%s)",
				tostring(level), tostring(ring ~= nil),
				tostring(base_x), tostring(base_y)))
		end
	end

	if ap ~= _last_ap then
		_last_ap = ap
		_call(ap_text, "set_text", tostring(ap))
	end
end

local function _safe_refresh(tag)
	local ok, err = pcall(_refresh)
	if not ok and _diag < 6 then
		_diag = _diag + 1
		_log("refresh出错(" .. tostring(tag) .. "): " .. tostring(err))
	end
end

if not HUDManager then
	_log("HUDManager 不存在")
	return
end

if HUDManager.update then
	Hooks:PostHook(HUDManager, "update", "HUDNumbers_Update", function()
		_safe_refresh("update")
	end)
else
	_log("HUDManager.update 不存在")
end

if HUDManager.init_hud then
	Hooks:PostHook(HUDManager, "init_hud", "HUDNumbers_InitHud", function()
		_last_hp = -1
		_last_ap = -1
		_diag = 0
		_safe_refresh("init_hud")
	end)
end

-- 跟着 HUD 一起显示/隐藏（不然 ESC 暂停时数字还浮在菜单上面）
if HUDManager.set_hud_visible then
	Hooks:PostHook(HUDManager, "set_hud_visible", "HUDNumbers_HudVisible", function(self, visible)
		for _, e in ipairs(_els) do
			_call(e, "set_visible", visible)
		end
	end)
end

_log("loaded")
