if SERVER then
	CLASS = nil
	return true
end

local StreamRadioLib = StreamRadioLib

if not istable(CLASS) then
	StreamRadioLib.ReloadClasses()
	return
end

local BASE = CLASS:GetBaseClass()
local g_classname = CLASS:GetClassname()

local catchAndErrorNoHaltWithStack = StreamRadioLib.Util.CatchAndErrorNoHaltWithStack

local g_renderTargetsCache = {}
local g_maxCacheCountPerResolution = 255
local g_maxSize = 8192

local function next2power(value)
	value = value or 0

	if value <= 0 then
		return 0, 0
	end

	value = math.Clamp(value, 0, g_maxSize)
	local log = math.ceil(math.log(value) / math.log(2))

	value = math.ceil(2 ^ log)

	return value, log
end

local function GetRenderTargetMaterial(tex)
	if not tex then
		return nil
	end

	if tex:IsError() then
		return nil
	end

	local name = tex:GetName()

	local materialParameters = {
		["$basetexture"] = name,
		["$vertexcolor"] = 1,
		["$vertexalpha"] = 1,
		["$nocull"] = 1,
		["$nolod"] = 1,
		["$selfillum"] = 1,
		["$translucent"] = 1,
	}

	local mat = CreateMaterial(name, "UnlitGeneric", materialParameters)

	if not mat then
		return nil
	end

	return mat
end

local function GetIdForSize(w, h)
	local w, wlog = next2power(w or 0)
	local h, hlog = next2power(h or 0)

	if w <= 0 then
		return nil
	end

	if h <= 0 then
		return nil
	end

	local sizeId = bit.bor(bit.lshift(wlog, 4), hlog)
	return sizeId
end

local function GetCacheForSize(w, h)
	local sizeId = GetIdForSize(w, h)
	if not sizeId then
		return nil
	end

	local cacheItem = g_renderTargetsCache[sizeId] or {}
	g_renderTargetsCache[sizeId] = cacheItem

	return cacheItem
end

local function GetCacheCountForSize(w, h)
	local cache = GetCacheForSize(w, h)

	if not cache then
		return 0
	end

	return #cache
end

local function ClearRT(rt)
	if not rt then
		return
	end

	render.PushRenderTarget(rt.tex, 0, 0, rt.w, rt.h)
		render.Clear(0, 0, 0, 0, true)
	render.PopRenderTarget()
end

local function FreeCache(rt)
	if not rt then
		return
	end

	local w = rt.w or 0
	local h = rt.h or 0
	local index = rt.index or 0

	local cache = GetCacheForSize(w, h)
	if not cache then
		return
	end

	local item = cache[index]
	if not item then
		return
	end

	ClearRT(item)
	item.free = true
end

local function RecycleCache(rt)
	if not rt then
		return
	end

	local w = rt.w or 0
	local h = rt.h or 0
	local index = rt.index or 0

	local cache = GetCacheForSize(w, h)
	if not cache then
		return
	end

	local item = cache[index]
	if not item then
		return
	end

	ClearRT(item)
	item.free = false
end


local function GetRendertargetName(w, h, index)
	w = next2power(w or 0)
	h = next2power(h or 0)

	local sizeId = GetIdForSize(w, h)
	if not sizeId then
		return nil
	end

	index = index or (GetCacheCountForSize(w, h) + 1)

	local name = string.format("3dstreamradio-rt_cls-%s_0x%02x_%ix%i_id-%i", g_classname, sizeId, w, h, index)
	name = string.lower(name or "")
	name = string.Trim(name)
	name = string.gsub(name, "[%s\\.]", "_" )

	return name
end

function CLASS:Create()
	BASE.Create(self)

	self.Size = Vector()
	self.Pos = Vector()

	self.Settings = self:CreateListener({
		Framerate = 0,
		Disabled = false,
	}, function(this, key, value)
		if key == "Disabled" then
			if value then
				self:Free()
			else
				self:CreateRendertarget()
			end

			return
		end
	end)
end

function CLASS:GetCache()
	local w, h = self:GetSize()
	local cache = GetCacheForSize(w, h)

	if not cache then
		return nil
	end

	for i, v in ipairs(cache) do
		if not v.free then
			continue
		end

		return v
	end

	return nil
end

function CLASS:SetCache(name, mat, tex)
	if not name then return nil end
	if not mat then return nil end
	if not tex then return nil end

	local w, h = tex:Width(), tex:Height()
	local cache = GetCacheForSize(w, h)

	if not cache then
		return nil
	end

	local rt = {}
	local index = #cache + 1

	rt.free = false
	rt.name = name
	rt.mat = mat
	rt.tex = tex
	rt.index = index

	rt.w = w
	rt.h = h

	cache[index] = rt
	return rt
end

function CLASS:GetCacheCount()
	local w, h = self:GetSize()
	return GetCacheCountForSize(w, h)
end

function CLASS:Free()
	local rt = self._RT

	if rt then
		FreeCache(rt)
		self:CallHook("OnRendertargetRemove")
	end

	self._RT = nil
	self._renderNextTime = nil
end

function CLASS:CreateRendertarget()
	self:Free()

	self._RT = self:CreateRendertargetInternal()

	if self._RT then
		self:Update()
		self:CallHook("OnRendertargetCreate")
	end
end

function CLASS:CreateRendertargetInternal()
	if self:IsDisabled() then
		return nil
	end

	local cachert = self:GetCache()
	if cachert then
		RecycleCache(cachert)
		return cachert
	end

	if self:GetCacheCount() >= g_maxCacheCountPerResolution then
		return nil
	end

	local w, h = self:GetSize()

	local name = GetRendertargetName(w, h)
	if not name then
		return nil
	end

	-- No ENUMS for these values are available in the game.
	-- https://wiki.facepunch.com/gmod/Enums/TEXTUREFLAGS
	local textureFlags = bit.bor(
		4,    -- TEXTUREFLAGS_CLAMPS
		8,    -- TEXTUREFLAGS_CLAMPT
		16,   -- TEXTUREFLAGS_ANISOTROPIC
		32,   -- TEXTUREFLAGS_HINT_DXT5
		512,  -- TEXTUREFLAGS_NOLOD
		8192  -- TEXTUREFLAGS_EIGHTBITALPHA
	)

	local tex = GetRenderTargetEx(
		name, w, h,
		RT_SIZE_NO_CHANGE,
		MATERIAL_RT_DEPTH_SEPARATE,
		textureFlags,
		0,
		IMAGE_FORMAT_RGBA8888
	)

	local mat = GetRenderTargetMaterial(tex)

	local rt = self:SetCache(name, mat, tex)
	if not rt then
		return nil
	end

	ClearRT(rt)
	return rt
end

function CLASS:Update()
	if self:IsDisabled() then return false end

	local rt = self._RT
	if not rt then return false end

	local now = SysTime()
	local framerate = self.Settings.Framerate or 0
	local min_rtframetime = 1 / math.max(framerate, 2)
	local renderNextTime = self._renderNextTime or 0

	if renderNextTime > now then
		return false
	end

	self:ProfilerStart("Render")
	render.PushRenderTarget(rt.tex, 0, 0, rt.w, rt.h)
		render.Clear(0, 0, 0, 0, true)
		cam.Start2D()
			catchAndErrorNoHaltWithStack(self.CallHook, self, "OnRender")
		cam.End2D()
	render.PopRenderTarget()
	self:ProfilerEnd("Render")

	self._renderNextTime = now + min_rtframetime
	return true
end

function CLASS:Remove()
	self:Free()
	BASE.Remove(self)
end

function CLASS:Clear()
	if self:IsDisabled() then return end
	ClearRT(self._RT)

	self._renderNextTime = nil
end

function CLASS:Render()
	if self:IsDisabled() then return end

	local rt = self._RT
	if not rt then return end

	local mat = rt.mat

	local x, y = self:GetPos()
	local w, h = self:GetSize()

	surface.SetMaterial(mat)
	surface.DrawTexturedRectUV(x, y, w, h, 0, 0, 1, 1)
end

function CLASS:SetSize(w, h)
	local oldSize = self.Size
	local newSize = Vector(
		next2power(w),
		next2power(h),
		0
	)

	if oldSize == newSize then
		return
	end

	self:Free()
	self.Size = newSize
	self:CreateRendertarget()
end

function CLASS:GetSize()
	local size = self.Size

	return size.x or 0, size.y or 0
end

function CLASS:GetWidth()
	return self.Size.x
end

function CLASS:GetHeight()
	return self.Size.y
end

function CLASS:SetPos(x, y)
	local pos = self.Pos

	pos.x = x or 0
	pos.y = y or 0
end

function CLASS:GetPos()
	local pos = self.Pos

	return pos.x or 0, pos.y or 0
end

function CLASS:SetPosX(x)
	self.Pos.x = x or 0
end

function CLASS:GetPosX()
	return self.Pos.x
end

function CLASS:SetPosY(y)
	self.Pos.y = y or 0
end

function CLASS:GetPosY()
	return self.Pos.y
end

function CLASS:GetRendertargetName()
	local rt = self._RT

	if not rt then
		return nil
	end

	return rt.name
end

function CLASS:HasRendertarget()
	if self:IsDisabled() then return false end
	if self._RT then return true end
	return false
end

function CLASS:GetRendertarget()
	if self:IsDisabled() then return nil end
	return self._RT
end

function CLASS:GetTexture()
	if self:IsDisabled() then return nil end
	if not self._RT then return nil end
	return self._RT.tex
end

function CLASS:GetMaterial()
	if self:IsDisabled() then return nil end
	if not self._RT then return nil end
	return self._RT.mat
end

function CLASS:IsDisabled()
	return self.Settings.Disabled or false
end

function CLASS:IsEnabled()
	return not self.Settings.Disabled
end

function CLASS:SetEnabled(bool)
	self.Settings.Disabled = not bool
end

function CLASS:SetDisabled(bool)
	self.Settings.Disabled = bool or false
end

function CLASS:GetFramerate()
	return self.Settings.Framerate or 0
end

function CLASS:SetFramerate(rate)
	self.Settings.Framerate = rate or 0
end

function CLASS:__tostring()
	local name = self:GetRendertargetName() or "no rendertarget"
	if not self:HasRendertarget() then
		name = "no rendertarget"
	end

	return string.format("[%s][%s]", self.classname, name)
end

function CLASS:__eg(other)
	if self:GetRendertargetName() ~= other:GetRendertargetName() then
		return false
	end

	return true
end

return true

