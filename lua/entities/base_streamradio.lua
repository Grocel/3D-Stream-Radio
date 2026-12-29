AddCSLuaFile()

DEFINE_BASECLASS("base_anim")

local StreamRadioLib = StreamRadioLib

local LIBWire = StreamRadioLib.Wire
local LIBUtil = StreamRadioLib.Util
local LIBHook = StreamRadioLib.Hook
local LIBString = StreamRadioLib.String

local WireLib = WireLib

local g_isLoaded = StreamRadioLib and StreamRadioLib.Loaded
local g_isWiremodLoaded = g_isLoaded and LIBWire.HasWiremod()

ENT.__IsRadio = true

ENT.Editable = false
ENT.Spawnable = false
ENT.AdminOnly = false

function ENT:SetupDataTables()
	StreamRadioLib.RegisterRadio(self)

	self._Old = self._Old or {}
	self._NetworkObjectMap = self._NetworkObjectMap or {}
	self._NetworkObjectMapCallbacks = self._NetworkObjectMapCallbacks or {}

	self:NetworkVar("String", "DataContainer1")
	self:NetworkVar("String", "DataContainer2")
	self:NetworkVar("String", "DataContainer3")
	self:NetworkVar("String", "DataContainer4")

	self:NetworkVar("Bool", "InternalLoop")

	self:NetworkVar("Int", "InternalPlayMode")

	self:NetworkVar("Float", "InternalMasterTime")
	self:NetworkVar("Float", "InternalVolume")

	self:NetworkVar("Entity", "RadioOwner")
	self:NetworkVar("Entity", "LastUser")
	self:NetworkVar("Entity", "LastUsingEntity")

	self:NetworkVarNotify("InternalLoop", function(this, name, oldv, newv)
		this:CallNetworkValueCallbackForObject("stream", "Loop", oldv, newv)
	end)

	self:NetworkVarNotify("InternalVolume", function(this, name, oldv, newv)
		this:CallNetworkValueCallbackForObject("stream", "Volume", oldv, newv)
	end)

	self:NetworkVarNotify("InternalPlayMode", function(this, name, oldv, newv)
		this:CallNetworkValueCallbackForObject("stream", "PlayMode", oldv, newv)
	end)

	self:NetworkVarNotify("DataContainer1", self.HandleDataContainerUpdateNextTick)
	self:NetworkVarNotify("DataContainer2", self.HandleDataContainerUpdateNextTick)
	self:NetworkVarNotify("DataContainer3", self.HandleDataContainerUpdateNextTick)

	local firstContainerUpdate = true

	self:NetworkVarNotify("DataContainer4", function(this, name, oldv, newv)
		self:HandleDataContainerUpdateNextTick()

		if firstContainerUpdate then
			self:HandleDataContainerUpdate()
			firstContainerUpdate = nil
		end
	end)
end

function ENT:HandleDataContainerUpdateNextTick()
	self._DataContainerUpdate = true
end

local g_containerDataSlots = 10

function ENT:HandleDataContainerUpdate()
	self._DataContainer = nil

	local data = {
		self:GetDataContainer1() or "",
		self:GetDataContainer2() or "",
		self:GetDataContainer3() or "",
		self:GetDataContainer4() or "",
	}

	data = table.concat(data)
	data = LIBString.GetBinaryPacker():Separate(data)

	self._DataContainer = data

	if SERVER then
		self._DataContainerBuffer = data
	end

	self:OnDataContainerUpdate(data)
end

function ENT:SetDataContainer(data)
	if CLIENT then
		return
	end

	local tmp = {}

	for i = 1, g_containerDataSlots do
		local v = data[i] or ""
		tmp[i] = v
	end

	data = LIBString.GetBinaryPacker():Concat(tmp)

	local len = #data

	if len > 2000 then
		error(string.format("SetDataContainer: Data is longer than 2000 bytes, got %i bytes.", len))
		return
	end

	local c1 = string.sub(data, 1, 500)
	local c2 = string.sub(data, 501, 1000)
	local c3 = string.sub(data, 1001, 1500)
	local c4 = string.sub(data, 1501, 2000)

	self:SetDataContainer1(c1)
	self:SetDataContainer2(c2)
	self:SetDataContainer3(c3)
	self:SetDataContainer4(c4)

	self:HandleDataContainerUpdateNextTick()
end

function ENT:SetDataContainerFromBufferNextTick()
	self._DataContainerBufferPull = true
end

function ENT:SetDataContainerFromBuffer()
	self:SetDataContainer(self._DataContainerBuffer)
end

function ENT:SetDataContainerBufferParameter(slot, value)
	if CLIENT then
		return
	end

	if slot > g_containerDataSlots then
		error("above max slot")
		return
	end

	self._DataContainerBuffer[slot] = value
	self:SetDataContainerFromBufferNextTick()
end

function ENT:GetDataContainerParameter(slot, fromBuffer)
	if slot > g_containerDataSlots then
		error("above max slot")
		return
	end

	local dataContainer = nil

	if SERVER and fromBuffer then
		dataContainer = self._DataContainerBuffer
	else
		dataContainer = self._DataContainer
	end

	if not dataContainer then
		return nil
	end

	return dataContainer[slot]
end

function ENT:OnDataContainerUpdate()
	local oldContainer = self._Old.DataContainer or {}
	self._Old.DataContainer = oldContainer

	local internalStreamName = self:GetInternalStreamName()
	local internalStreamURL = self:GetInternalStreamURL()

	local oldInternalStreamName = oldContainer["internalStreamName"]
	local oldInternalStreamURL = oldContainer["internalStreamURL"]

	if oldInternalStreamName ~= internalStreamName then
		self:CallNetworkValueCallbackForObject("stream", "Name", oldInternalStreamName, internalStreamName)
	end

	if oldInternalStreamURL ~= internalStreamURL then
		self:CallNetworkValueCallbackForObject("stream", "URL", oldInternalStreamURL, internalStreamURL)
	end

	oldContainer["internalStreamName"] = internalStreamName
	oldContainer["internalStreamURL"] = internalStreamURL
end

function ENT:GetNetworkValueForObject(objName, key)
	local handlers = self._NetworkObjectMap[objName]
	local handler = handlers and handlers[key]
	local getter = handler and handler.getter

	if not getter then
		error(string.format("No getter for '%s' | '%s' found!", objName, key))
		return nil
	end

	local value = getter(self, objName, key)
	return value
end

function ENT:SetNetworkValueForObject(objName, key, value)
	local handlers = self._NetworkObjectMap[objName]
	local handlerItem = handlers and handlers[key]
	local setter = handlerItem and handlerItem.setter

	if not setter then
		error(string.format("No setter for '%s' | '%s' found!", objName, key))
		return
	end

	local lastvalue = handlerItem.lastvalue
	handlerItem.lastvalue = value

	if lastvalue ~= nil and lastvalue == value then
		return
	end

	setter(self, objName, key, value)
end

function ENT:SetNetworkValueCallbackForObject(objName, key, proxyfunc)
	self._NetworkObjectMapCallbacks[objName] = self._NetworkObjectMapCallbacks[objName] or {}
	self._NetworkObjectMapCallbacks[objName][key] = {
		proxyfunc = proxyfunc
	}
end

function ENT:CallNetworkValueCallbackForObject(objName, key, oldv, newv)
	local callbacks = self._NetworkObjectMapCallbacks[objName]
	local callbackItem = callbacks and callbacks[key]
	local proxyfunc = callbackItem and callbackItem.proxyfunc

	if not proxyfunc then
		return
	end

	proxyfunc(self, oldv, newv)
end

function ENT:AddObjectNetworkHandler(params)
	local obj = params.obj
	local key = params.key
	local getter = params.getter
	local setter = params.setter

	self._NetworkObjectMap[obj] = self._NetworkObjectMap[obj] or {}
	self._NetworkObjectMap[obj][key] = {
		obj = obj,
		key = key,
		getter = getter,
		setter = setter,
	}
end

function ENT:InitializeObjectNetworkMap()
	self:AddObjectNetworkHandler({
		obj = "stream",
		key = "URL",
		getter = function(self, obj, key)
			return self:GetInternalStreamURL()
		end,
		setter = function(this, obj, key, value)
			self:SetInternalStreamURL(value)
		end,
	})

	self:AddObjectNetworkHandler({
		obj = "stream",
		key = "Name",
		getter = function(this, obj, key)
			return this:GetInternalStreamName()
		end,
		setter = function(this, obj, key, value)
			this:SetInternalStreamName(value)
		end,
	})

	self:AddObjectNetworkHandler({
		obj = "stream",
		key = "PlayMode",
		getter = function(this, obj, key)
			return this:GetInternalPlayMode()
		end,
		setter = function(this, obj, key, value)
			this:SetInternalPlayMode(value)
		end,
	})

	self:AddObjectNetworkHandler({
		obj = "stream",
		key = "Loop",
		getter = function(this, obj, key)
			return this:GetInternalLoop()
		end,
		setter = function(this, obj, key, value)
			this:SetInternalLoop(value)
		end,
	})

	self:AddObjectNetworkHandler({
		obj = "stream",
		key = "MasterTime",
		getter = function(this, obj, key)
			return this:GetInternalMasterTime()
		end,
		setter = function(this, obj, key, value)
			this:SetInternalMasterTime(value)
		end,
	})

	self:AddObjectNetworkHandler({
		obj = "stream",
		key = "Volume",
		getter = function(this, obj, key)
			return this:GetInternalVolume()
		end,
		setter = function(this, obj, key, value)
			this:SetInternalVolume(value)
		end,
	})
end

function ENT:SetInternalStreamURL(url)
	url = LIBString.TruncateStreamParameter(url)
	self:SetDataContainerBufferParameter(1, url)
end

function ENT:GetInternalStreamURL()
	return self:GetDataContainerParameter(1, true)
end

function ENT:SetInternalStreamName(name)
	name = LIBString.TruncateStreamParameter(name)
	self:SetDataContainerBufferParameter(2, name)
end

function ENT:GetInternalStreamName()
	return self:GetDataContainerParameter(2, true)
end

function ENT:SetAnim(animation, frame, rate)
	if not self.Animated or not self.AutomaticFrameAdvance then
		-- This must be run once on entities that will be animated
		self.Animated = true
		self:SetAutomaticFrameAdvance(true)
	end

	self:ResetSequence(animation or 0)
	self:SetCycle(frame or 0)
	self:SetPlaybackRate(rate or 1)
end

function ENT:EmitSoundIfExist(name, ...)
	name = name or ""
	if name == "" then
		return
	end

	self:EmitSound(name, ...)
end

function ENT:RegisterDupePose(name)
	self.DupePoses = self.DupePoses or {}
	self.DupePoses[name] = true
end

function ENT:GetDupePoses()
	self.DupePoses = self.DupePoses or {}

	local PoseParameter = {}
	for name, value in pairs( self.DupePoses ) do
		if not value then continue end
		PoseParameter[name] = self:GetPoseParameter( name )
	end

	return PoseParameter
end

function ENT:SetDupePoses( PoseParameter )
	PoseParameter = PoseParameter or {}

	for name, value in pairs( PoseParameter ) do
		if not value then continue end
		self:SetPoseParameter( name, value )
	end
end

function ENT:AddObjToNwRegister(obj)
	if not IsValid(obj) then return end

	obj:AddToNwRegister(self._3dstraemradio_classobjs_nw_register)
end

function ENT:GetOrCreateStream()
	local stream = self.StreamObj

	if not g_isLoaded then
		if IsValid(stream) then
			stream:Remove()
		end

		self.StreamObj = nil
		stream = nil

		return nil
	end

	if IsValid(stream) then
		return stream
	end

	self.StreamObj = nil

	stream = StreamRadioLib.CreateOBJ("stream")
	if not IsValid(stream) then
		return nil
	end

	self.StreamObj = stream

	local function call(name, ...)
		if not IsValid( self ) then
			return
		end

		local func = self[name]

		if not isfunction(func) then
			return nil
		end

		return func(self, ...)
	end

	stream.OnConnect = function( ... )
		return call("StreamOnConnect", ...)
	end

	stream.OnError = function( ... )
		return call("StreamOnError", ...)
	end

	stream.OnClose = function( ... )
		return call("StreamOnClose", ...)
	end

	stream.OnRetry = function( ... )
		return call("StreamOnRetry", ...)
	end

	stream.OnSearch = function( ... )
		return call("StreamOnSearch", ...)
	end

	stream.CanSkipUrlChecks = function( ... )
		return call("StreamCanSkipUrlChecks", ...)
	end

	stream.CanBypassUrlBlock = function( ... )
		return call("StreamCanBypassUrlBlock", ...)
	end

	stream.OnMute = function( ... )
		return call("StreamOnMute", ...)
	end

	stream.OnTrackEnd = function( ... )
		return call("StreamOnTrackEnd", ...)
	end

	stream:SetEvent("OnPlayModeChange", tostring(self) .. "_base", function(...)
		return call("StreamOnPlayModeChange", ...)
	end)

	stream:SetName("stream")
	stream:SetEntity(self)

	self:AddObjToNwRegister(stream)

	stream:ActivateNetworkedMode()
	stream:OnClose()

	return stream
end

function ENT:StreamOnConnect()
	self:CheckTransmitState()

	return true
end

function ENT:StreamOnSearch()
	self:CheckTransmitState()

	return true
end

function ENT:StreamCanSkipUrlChecks()
	return false
end

function ENT:StreamCanBypassUrlBlock(blockedByHook)
	if blockedByHook then
		-- was blocked by external code
		return false
	end

	if not StreamRadioLib.IsUrlWhitelistAdminRadioTrusted() then
		return false
	end

	local owner = self:GetRealRadioOwner()
	if LIBUtil.IsAdmin(owner) then
		-- Admins are allowed to bypass built-in whitelisting for better UX.
		return true
	end

	return false
end

function ENT:StreamOnRetry()
	self:CheckTransmitState()

	return true
end

function ENT:StreamOnError()
	self:CheckTransmitState()
end

function ENT:StreamOnClose()
	self:CheckTransmitState()
end

function ENT:StreamOnPlayModeChange()
	self:CheckTransmitState()
end

function ENT:IsStreaming()
	local stream = self.StreamObj

	if not IsValid(stream) then
		return false
	end

	if not IsValid(stream:GetChannel()) then
		return false
	end

	return true
end

function ENT:HasStream()
	local stream = self.StreamObj

	if not IsValid(stream) then
		return false
	end

	return true
end

function ENT:GetStreamObject()
	if not self:HasStream() then
		return nil
	end

	return self.StreamObj
end

function ENT:SetSoundPosAngOffset(pos, ang)
	self.SoundPosOffset = pos
	self.SoundAngOffset = ang
end

function ENT:GetSoundPosAngOffset()
	return self.SoundPosOffset, self.SoundAngOffset
end

local ang_zero = Angle()
local vec_zero = Vector()

function ENT:CalcSoundPosAngWorld()
	local pos = self:GetPos()
	local ang = self:GetAngles()

	local spos, sang = LocalToWorld(self.SoundPosOffset or vec_zero, self.SoundAngOffset or ang_zero, pos, ang)

	self.SoundPos = spos
	self.SoundAng = sang

	return spos, sang
end

function ENT:DistanceToEntity(ent, pos1, pos2)
	if not g_isLoaded then
		return 0
	end

	if not pos1 then
		pos1 = self.SoundPos
	end

	if not pos1 then
		return 0
	end

	if pos2 then
		return pos2:Distance(pos1)
	end

	pos2 = StreamRadioLib.GetCameraPos(ent)

	if not pos2 then
		return 0
	end

	return pos2:Distance(pos1)
end

function ENT:DistToSqrToEntity(ent, pos1, pos2)
	if not g_isLoaded then
		return 0
	end

	if not pos1 then
		pos1 = self.SoundPos
	end

	if not pos1 then
		return 0
	end

	if pos2 then
		return pos2:DistToSqr(pos1)
	end

	pos2 = StreamRadioLib.GetCameraPos(ent)

	if not pos2 then
		return 0
	end

	return pos2:DistToSqr(pos1)
end

function ENT:CheckDistanceToEntity(ent, maxDist, pos1, pos2)
	local maxDistSqr = maxDist * maxDist
	local distSqr = self:DistToSqrToEntity(ent, pos1, pos2)

	if distSqr > maxDistSqr then
		return false
	end

	return true
end

function ENT:GetRealRadioOwner()
	local getCPPIOwner = self.CPPIGetOwner
	if isfunction(getCPPIOwner) then
		local owner = getCPPIOwner(self)

		if isentity(owner) and IsValid(owner) then
			return owner
		end
	end

	local getRadioOwner = self.GetRadioOwner
	if isfunction(getRadioOwner) then
		local owner = getRadioOwner(self)

		if IsValid(owner) then
			return owner
		end
	end

	return nil
end

function ENT:Initialize()
	if g_isLoaded then
		StreamRadioLib.RegisterRadio(self)
	end

	self._Old = self._Old or {}
	self._DataContainerBuffer = self._DataContainerBuffer or {}

	self._NetworkObjectMap = self._NetworkObjectMap or {}
	self._NetworkObjectMapCallbacks = self._NetworkObjectMapCallbacks or {}

	self:InitializeObjectNetworkMap()

	self._3dstraemradio_classobjs_nw_register = {}

	if SERVER then
		self._WireOutputCache = {}
	end

	self:GetOrCreateStream()
	self:CheckTransmitState()

	self:HandleDataContainerUpdateNextTick()
end

function ENT:OnTakeDamage(dmg)
	self:TakePhysicsDamage(dmg)
end

function ENT:OnReloaded()
	if CLIENT then return end
	self:Remove()
end

function ENT:IsMutedForPlayer(ply)
	if not g_isLoaded then
		return true
	end

	if not IsValid(ply) and CLIENT then
		ply = LocalPlayer()
	end

	if not IsValid(ply) then return true end
	if not ply:IsPlayer() then return true end
	if ply:IsBot() then return true end

	if StreamRadioLib.IsMuted(ply, self:GetRealRadioOwner()) then
		return true
	end

	local mutedist = math.min(self:GetRadius() + 1000, StreamRadioLib.GetMuteDistance(ply))
	local camPos = nil

	if CLIENT then
		camPos = StreamRadioLib.GetCameraViewPos(ply)
	end

	if not self:CheckDistanceToEntity(ply, mutedist, nil, camPos) then
		return true
	end

	return false
end

function ENT:IsMutedForAll()
	if not g_isLoaded then
		return true
	end

	if self:GetSVMute() then
		return true
	end

	local allplayers = player.GetHumans()

	for k, v in pairs(allplayers) do
		if not IsValid(v) then continue end

		local muted = self:IsMutedForPlayer(v)
		if muted then continue end

		return false
	end

	return true
end

function ENT:CheckTransmitState()
	if CLIENT then return end

	self._TransmitCheck = true
	self._LastTransmitCheck = CurTime()
end

function ENT:UpdateTransmitState()
	local stream = self.StreamObj

	if not IsValid(stream) then
		return TRANSMIT_PVS
	end

	if stream:IsStopMode() then return TRANSMIT_PVS end
	if stream:GetURL() == "" then return TRANSMIT_PVS end
	if self:IsMutedForAll() then return TRANSMIT_PVS end

	return TRANSMIT_ALWAYS
end

function ENT:PostFakeRemove( )
	if not g_isLoaded then
		return
	end

	StreamRadioLib.RegisterRadio(self)
end

function ENT:OnRemove()
	local stream = self.StreamObj
	local creationID = self:GetCreationID()

	local classobjs_data = self._3dstreamradio_classobjs_data
	local classobjs_nw_register = self._3dstraemradio_classobjs_nw_register

	-- We run it in a timer to ensure the entity is actually gone
	timer.Simple( 0.05, function()
		if IsValid(self) then
			self:PostFakeRemove()
			return
		end

		if IsValid(stream) then
			stream:Remove()
			stream = nil
		end

		if g_isLoaded then
			StreamRadioLib.UnregisterRadio(creationID)

			LIBUtil.EmptyTableSafe(classobjs_data)
			LIBUtil.EmptyTableSafe(classobjs_nw_register)
		end
	end)

	if SERVER then
		self:StopStreamInternal()

		if g_isWiremodLoaded then
			WireLib.Remove(self)
		end
	end

	BaseClass.OnRemove(self)
end

function ENT:NonDormantThink()
	-- Override me
end

function ENT:FastThink()
	local pos, ang = self:CalcSoundPosAngWorld()

	if SERVER then
		if g_isWiremodLoaded then
			self:WiremodThink()
		end
	else
		local stream = self.StreamObj

		if CLIENT and self:ShowDebug() then
			local channeltext = "no sound"

			if stream then
				channeltext = tostring(stream)
			end

			channeltext = string.format("Sound pos, channel: %s", channeltext)

			debugoverlay.Axis(pos, ang, 5, 0.05, color_white)
			debugoverlay.EntityTextAtPosition(pos, 1, channeltext, 0.05, color_white)
		end

		if IsValid(stream) then
			stream:Set3DPosition(pos, ang:Forward())
		end
	end

	if SERVER and self._DataContainerBufferPull then
		self:SetDataContainerFromBuffer()
		self._DataContainerBufferPull = nil
	end

	if self._DataContainerUpdate then
		self:HandleDataContainerUpdate()
		self._DataContainerUpdate = nil
	end
end

function ENT:Think()
	BaseClass.Think(self)

	if CLIENT and self:IsDormant() then
	 	return
	end

	if g_isLoaded then
		self:InternalThink()
	end

	if SERVER then
		self:NextThink(CurTime() + 0.1)
	end

	return true
end

function ENT:InternalThink()
	local now = CurTime()

	self._nextSlowThink = self._nextSlowThink or 0

	if self._nextSlowThink < now then
		self:InternalSlowThink()
		self._nextSlowThink = now + 0.20
	end
end

function ENT:InternalSlowThink()
	local now = CurTime()

	StreamRadioLib.RegisterRadio(self)

	self._beingLookedAtCache = nil
	self._showDebugCache = nil

	if SERVER then
		if self._TransmitCheck then
			self:AddEFlags(EFL_FORCE_CHECK_TRANSMIT)
			self._TransmitCheck = nil
		end

		local nextTransmitCheck = (self._LastTransmitCheck or 0) + 2.5
		if now >= nextTransmitCheck then
			self:CheckTransmitState()
		end
	else
		if g_isWiremodLoaded then
			if now >= (self._NextRBUpdate or 0) then
				Wire_UpdateRenderBounds(self)
				self._NextRBUpdate = now + math.random(30, 100) / 10
			end
		end
	end
end

function ENT:StopStreamInternal()
	if not SERVER then return end

	local stream = self.StreamObj
	if not IsValid(stream) then return end

	stream:Stop()
	stream:SetURL("")
	stream:SetStreamName("")
end

function ENT:PlayStreamInternal(url, name)
	if not SERVER then return end

	local stream = self.StreamObj
	if not IsValid(stream) then return end

	url = LIBString.TruncateStreamParameter(url)
	name = LIBString.TruncateStreamParameter(name)

	if url == "" then
		self:StopStreamInternal()
		return
	end

	if name == "" then
		name = url
	end

	stream:RemoveChannel(true)
	stream:SetURL(url)
	stream:SetStreamName(name)
	stream:Play(true)

	self:OnPlayStreamInternal(url, name)
end

function ENT:OnPlayStreamInternal(url, name)
	local owner = self:GetRealRadioOwner()
	local lastUser = self:GetLastUser()

	if not IsValid(lastUser) then
		lastUser = owner
	end

	LIBHook.RunCustom("OnPlayStream", url, name, self, lastUser)
end

function ENT:GetStreamURL()
	local stream = self.StreamObj

	if not IsValid(stream) then
		return ""
	end

	return stream:GetURL()
end

function ENT:GetStreamName()
	local stream = self.StreamObj

	if not IsValid(stream) then
		return ""
	end

	return stream:GetStreamName()
end

if SERVER then
	function ENT:SetStreamURL(url)
		local stream = self.StreamObj

		if not IsValid(stream) then
			return
		end

		url = LIBString.TruncateStreamParameter(url)
		stream:SetURL(url)
	end

	function ENT:SetStreamName(name)
		local stream = self.StreamObj

		if not IsValid(stream) then
			return
		end

		name = LIBString.TruncateStreamParameter(name)
		stream:SetStreamName(name)
	end
end

function ENT:ShowDebug()
	if self._showDebugCache ~= nil then
		return self._showDebugCache
	end

	self._showDebugCache = false

	if not LIBUtil.IsDebug() then
		return false
	end

	if CLIENT and not self:IsBeingLookedAt() then
		return false
	end

	self._showDebugCache = true
	return true
end

if CLIENT then
	function ENT:DrawTranslucent(flags)
		self:DrawModel(flags)

		if not g_isWiremodLoaded then return end
		Wire_Render(self)
	end

	function ENT:BeingLookedAtByLocalPlayer()
		local ply = LocalPlayer()
		if not IsValid( ply ) then
			return false
		end

		if not self:CheckDistanceToEntity(ply, 256) then
			return false
		end

		local tr = StreamRadioLib.Trace(ply)
		if not tr then
			return false
		end

		return tr.Entity == self
	end

	function ENT:IsBeingLookedAt()
		if self._beingLookedAtCache ~= nil then
			return self._beingLookedAtCache
		end

		local beingLookedAt = self:BeingLookedAtByLocalPlayer()
		self._beingLookedAtCache = beingLookedAt

		return beingLookedAt
	end

	return
else
	function ENT:WiremodThink()
		-- Override me
	end

	function ENT:AddWireInput(name, ptype, desc)
		if not g_isWiremodLoaded then return end

		name = string.Trim(tostring(name or ""))
		ptype = string.upper(string.Trim(tostring(ptype or "NORMAL")))
		desc = string.Trim(tostring(desc or ""))

		self._wireports = self._wireports or {}
		local wireports = self._wireports

		wireports.In = wireports.In or {}
		local inputs = wireports.In

		inputs.names = inputs.names or {}
		inputs.types = inputs.types or {}
		inputs.descs = inputs.descs or {}

		inputs.once = inputs.once or {}
		if inputs.once[name] then return end

		inputs.names[#inputs.names + 1] = name
		inputs.types[#inputs.types + 1] = ptype
		inputs.descs[#inputs.descs + 1] = desc
		inputs.once[name] = true
	end

	function ENT:AddWireOutput(name, ptype, desc)
		if not g_isWiremodLoaded then return end

		name = string.Trim(tostring(name or ""))
		ptype = string.upper(string.Trim(tostring(ptype or "NORMAL")))
		desc = string.Trim(tostring(desc or ""))

		self._wireports = self._wireports or {}
		local wireports = self._wireports

		wireports.Out = wireports.Out or {}
		local outputs = wireports.Out

		outputs.names = outputs.names or {}
		outputs.types = outputs.types or {}
		outputs.descs = outputs.descs or {}

		outputs.once = outputs.once or {}
		if outputs.once[name] then return end

		outputs.names[#outputs.names + 1] = name
		outputs.types[#outputs.types + 1] = ptype
		outputs.descs[#outputs.descs + 1] = desc
		outputs.once[name] = true
	end

	function ENT:InitWirePorts()
		if not g_isWiremodLoaded then return end

		if not self._wireports then return end

		if self._wireports.In then
			self.Inputs = WireLib.CreateSpecialInputs(self, self._wireports.In.names, self._wireports.In.types, self._wireports.In.descs)
		end

		if self._wireports.Out then
			self.Outputs = WireLib.CreateSpecialOutputs(self, self._wireports.Out.names, self._wireports.Out.types, self._wireports.Out.descs)
		end

		self._wireports = nil
	end

	function ENT:IsConnectedInputWire(name)
		if not g_isWiremodLoaded then return false end

		local wireinputs = self.Inputs
		if not istable(wireinputs) then return false end

		local wireinput = wireinputs[name]
		if not istable(wireinput) then return false end
		if not IsValid(wireinput.Src) then return false end

		return true
	end

	function ENT:IsConnectedOutputWire(name)
		if not g_isWiremodLoaded then return false end

		local wireoutputs = self.Outputs
		if not istable(wireoutputs) then return false end

		local wireoutput = wireoutputs[name]
		if not istable(wireoutput) then return false end
		if not istable(wireoutput.Connected) then return false end
		if not istable(wireoutput.Connected[1]) then return false end
		if not IsValid(wireoutput.Connected[1].Entity) then return false end

		return true
	end

	function ENT:HasWirelink(name)
		if not g_isWiremodLoaded then return false end

		local wireoutputs = self.Outputs
		if not istable(wireoutputs) then return false end

		local wireoutput = wireoutputs[name]
		if not istable(wireoutput) then return false end

		local value = wireoutput.Value
		if not isentity(value) then return false end
		if not IsValid(value) then return false end

		return true
	end

	local g_wirelinkName = "wirelink"

	function ENT:IsConnectedWirelink()
		if not g_isWiremodLoaded then return false end

		if not self.extended then
			-- wirelink had not been created yet
			return false
		end

		if self:HasWirelink(g_wirelinkName) then
			-- wirelink had been triggered via E2 code
			return true
		end

		if self:IsConnectedOutputWire(g_wirelinkName) then
			-- wirelink had been connected via Wire Tool
			return true
		end

		return false
	end

	function ENT:TriggerWireOutput(name, value)
		if not g_isWiremodLoaded then return end

		if isbool(value) or value == nil then
			value = value and 1 or 0
		end

		if value == self._WireOutputCache[name] and not istable(value) then return end
		self._WireOutputCache[name] = value

		WireLib.TriggerOutput(self, name, value)
	end

	function ENT:TriggerInput(name, value, ext)
		local wired = self:IsConnectedInputWire(name) or self:IsConnectedWirelink() or istable(ext) and ext.wirelink
		self:OnWireInputTrigger(name, value, wired)
	end

	function ENT:OnWireInputTrigger(name, value, wired)
		-- Override me
	end

	function ENT:OnRestore()
		if not g_isWiremodLoaded then return end

		WireLib.Restored( self )
	end

	function ENT:SetDupeData(key, value)
		self.DupeData = self.DupeData or {}
		self.DupeData[key] = table.Copy(value)
	end

	function ENT:GetDupeData(key)
		self.DupeData = self.DupeData or {}
		return self.DupeData[key]
	end

	function ENT:PermaPropSave()
		return {}
	end

	function ENT:PermaPropLoad(data)
		return true
	end

	function ENT:OnEntityCopyTableFinish(data)
		local done = {}

		-- Filter out all variables/members with an storable values
		-- to avoid any abnormal, invalid or unexpectedly shared entity stats on duping (especially for Garry-Dupe)
		local function recursive_filter(tab, newtable)
			if done[tab] then return tab end
			done[tab] = true

			if newtable then
				for k, v in pairs(tab) do
					if isfunction(k) or isfunction(v) then
						continue
					end

					if isentity(k) or isentity(v) then
						continue
					end

					if istable(k) then
						k = recursive_filter(k, {})
					end

					if istable(v) then
						newtable[k] = recursive_filter(v, {})
						continue
					end

					newtable[k] = v
				end

				return newtable
			end

			for k, v in pairs(tab) do
				if isfunction(k) or isfunction(v) then
					tab[k] = nil
					continue
				end

				if isentity(k) or isentity(v) then
					tab[k] = nil
					continue
				end

				if istable(k) then
					tab[k] = nil
					continue
				end

				if istable(v) then
					tab[k] = recursive_filter(v, {})
					continue
				end

				tab[k] = v
			end

			return tab
		end

		local EntityMods = data.EntityMods
		local PhysicsObjects = data.PhysicsObjects

		data.StreamObj = nil

		data._3dstreamradio_classobjs_data = nil
		data._3dstraemradio_classobjs_nw_register = nil
		data._NetworkObjectMap = nil
		data._NetworkObjectMapCallbacks = nil
		data._DataContainer = nil
		data._DataContainerBuffer = nil
		data._Old = nil

		data.pl = nil
		data.Owner = nil

		data.Inputs = nil
		data.Outputs = nil

		data.BaseClass = nil
		data.OnDieFunctions = nil
		data.PhysicsObjects = nil
		data.EntityMods = nil

		if self.OnSetupCopyData then
			self:OnSetupCopyData(data)
		end

		-- Filter out all variables/members with an underscore in the beginning
		-- to avoid any abnormal, invalid or unexpectedly shared entity stats on duping (especially for Garry-Dupe)
		for k, v in pairs(data) do
			if isstring(k) and #k > 0 and k[1] == "_" then
				data[k] = nil
				continue
			end
		end

		recursive_filter(data)
		data.EntityMods = EntityMods
		data.PhysicsObjects = PhysicsObjects
	end

	function ENT:PreEntityCopy()
		if g_isWiremodLoaded then
			self:SetDupeData("Wire", WireLib.BuildDupeInfo(self))
		end

		local classsystem_classobjs_data = {}

		self:PreClasssystemCopy(classsystem_classobjs_data)

		self:SetDupeData("Classsystem", classsystem_classobjs_data)

		self:SetDupeData("Skin", {
			Color = self:GetColor(),
			Skin = self:GetSkin(),
		})

		self:SetDupeData("DupePoses", self:GetDupePoses())

		if self.OnPreEntityCopy then
			self:OnPreEntityCopy()
		end

		duplicator.StoreEntityModifier(self, "DupeData", self.DupeData)
	end

	function ENT:PostEntityPaste( ply, ent, CreatedEntities )
		if not IsValid(ent) then return end
		if not ent.EntityMods then return end

		local dupeData = table.Copy(ent.EntityMods.DupeData or {})

		local WireData = dupeData.Wire
		dupeData.Wire = nil

		if g_isWiremodLoaded and WireData then
			WireLib.ApplyDupeInfo(ply, ent, WireData, function(id, default)
				if id == nil then return default end
				if id == 0 then return game.GetWorld() end

				local ident = CreatedEntities[id]

				if not IsValid(ident) then
					if isnumber(id) then
						ident = ents.GetByIndex(id)
					end
				end

				if not IsValid(ident) then
					ident = default
				end

				return ident
			end)

			WireData = nil
		end

		local classobjs_data = dupeData.Classsystem
		dupeData.Classsystem = nil

		ent._3dstreamradio_classobjs_data = classobjs_data

		ent:PostClasssystemPaste(classobjs_data)

		if dupeData.Skin then
			ent:SetSkin(dupeData.Skin.Skin or 0)
			ent:SetColor(dupeData.Skin.Color or color_white)
		end

		dupeData.Skin = nil

		ent:SetDupePoses(dupeData.DupePoses)
		dupeData.DupePoses = nil

		if not ent.DupeDataApply then return end

		for key, value in pairs(dupeData) do
			ent:DupeDataApply(key, value)
		end
	end

	function ENT:ReapplyClasssystemPaste()
		local data = self._3dstreamradio_classobjs_data

		if not data then
			return
		end

		self:PostClasssystemPaste(data)
	end

	function ENT:PostClasssystemPaste(data)
		local stream = self.StreamObj

		if not IsValid(stream) then
			return
		end

		stream:LoadFromDupe(data)
	end

	function ENT:PreClasssystemCopy(data)
		local stream = self.StreamObj

		if not IsValid(stream) then
			return
		end

		stream:LoadToDupe(data)
	end

	function ENT:OnSetupCopyData(data)
		-- override me
	end

	function ENT:OnPreEntityCopy()
		-- override me
	end

	function ENT:DupeDataApply(key, value)
		-- override me
	end
end
