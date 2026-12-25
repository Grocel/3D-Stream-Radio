AddCSLuaFile()
DEFINE_BASECLASS( "base_streamradio_gui" )

local StreamRadioLib = StreamRadioLib
local LIBWire = StreamRadioLib.Wire

local g_isLoaded = StreamRadioLib and StreamRadioLib.Loaded
local g_isWiremodLoaded = g_isLoaded and LIBWire.HasWiremod()

ENT.Spawnable = false
ENT.AdminOnly = false
ENT.Editable = true

ENT.PrintName = "Stream Radio"
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.WireDebugName = ENT.PrintName

ENT.Sounds_Tune = Sound("buttons/lightswitch2.wav")
ENT.Sounds_Noise = Sound("stream_radio/noise.wav")
ENT.Sounds_Use = Sound("common/wpn_select.wav")

function ENT:SetupDataTables()
	BaseClass.SetupDataTables(self)

	self:NetworkVar("Bool", "WireMode")

	self:NetworkVar("Bool", "WireMode")
	self:NetworkVar("Bool", "ToolMode")

	local adv_wire = nil

	if g_isWiremodLoaded then
		adv_wire = {
			KeyName = "DisableAdvancedOutputs",
			Edit = {
				category = "Wiremod",
				title = "Disable advanced outputs",
				type = "Boolean",
				order = 70,
			}
		}
	end

	self:NetworkVar("Bool", "DisableAdvancedOutputs", adv_wire)

	self:NetworkVar("Bool", "SVMute", {
		KeyName = "SVMute",
		Edit = {
			category = "Volume",
			title = "Entity Mute",
			type = "Boolean",
			order = 20
		}
	})

	self:NetworkVar("Float", "Volume", {
		KeyName = "Volume",
		Edit = {
			category = "Volume",
			title = "Entity Volume",
			type = "Float",
			order = 21,
			min = 0,
			max = 1,
		}
	})

	self:NetworkVar("Int", "Radius", {
		KeyName = "Radius",
		Edit = {
			category = "World Sound",
			title = "Radius",
			type = "Int",
			order = 30,
			min = 0,
			max = 5000,
		}
	})

	self:NetworkVar("Bool", "Sound3D", {
		KeyName = "Sound3D",
		Edit = {
			category = "World Sound",
			title = "Enable 3D sound",
			type = "Boolean",
			order = 31
		}
	})

	self:NetworkVar("Bool", "Loop", {
		KeyName = "Loop",
		Edit = {
			category = "Loop",
			title = "Enable song loop",
			type = "Boolean",
			order = 40
		}
	})

	self:NetworkVar( "Bool", "PlaylistLoop", {
		KeyName = "PlaylistLoop",
		Edit = {
			category = "Loop",
			title = "Enable playlist loop",
			type = "Boolean",
			order = 41
		}
	})

	self:NetworkVar("Bool", "CLMute", {
		KeyName = "CLMute",
		Edit = {
			category = "Volume",
			title = "Clientside Mute",
			type = "Boolean",
			order = 22,
		}
	})

	self:NetworkVar("Float", "CLVolume", {
		KeyName = "CLVolume",
		Edit = {
			category = "Volume",
			title = "Clientside Volume",
			type = "Float",
			order = 23,
			min = 0,
			max = 1,
		}
	})

	self:NetworkVar("Int", "MasterRadioId")
	self:NetworkVar("Int", "SuperMasterRadioId")

	self._radio_EditValue = self._radio_EditValue or self.EditValue
	self.EditValue = function(this, variable, value)
		-- This workaround allows for clientonly traffic on those data table vars. 

		if variable == "CLMute" then
			if SERVER then
				return
			end

			local mute = tobool(value)
			this:SetCLMute(mute)

			return
		end

		if variable == "CLVolume" then
			if SERVER then
				return
			end

			local volume = tonumber(value or 0) or 0
			this:SetCLVolume(volume)

			return
		end

		return this:_radio_EditValue(variable, value)
	end

	self:NetworkVarNotify("Loop", function(this, name, oldv, newv)
		if newv and SERVER then
			this:SetPlaylistLoop(false)
		end

		this:MarkForUpdatePlaybackLoopMode()
	end)

	self:NetworkVarNotify("PlaylistLoop", function(this, name, oldv, newv)
		if newv and SERVER then
			this:SetLoop(false)
		end

		this:MarkForUpdatePlaybackLoopMode()
	end)

	self:NetworkVarNotify("Volume", function(this, name, oldv, newv)
		this:CallNetworkValueCallbackForObject("stream", "Volume", oldv, newv)
	end)

	self:NetworkVarNotify("MasterRadioId", function(this, name, oldv, newv)
		this:HandleMasterRadioChange()
	end)

	self:NetworkVarNotify("SuperMasterRadioId", function(this, name, oldv, newv)
		this:HandleSuperMasterRadioChange()
	end)
end

function ENT:GetPlaybackLoopMode()
	local loop = self:GetLoop()
	local playlistLoop = self:GetPlaylistLoop()

	if loop then
		return StreamRadioLib.PLAYBACK_LOOP_MODE_SONG
	end

	if playlistLoop then
		return StreamRadioLib.PLAYBACK_LOOP_MODE_PLAYLIST
	end

	return StreamRadioLib.PLAYBACK_LOOP_MODE_NONE
end

function ENT:SetPlaybackLoopMode(loopMode)
	if CLIENT then return end

	self:SetLoop(false)
	self:SetPlaylistLoop(false)

	if loopMode == StreamRadioLib.PLAYBACK_LOOP_MODE_PLAYLIST then
		self:SetPlaylistLoop(true)
	elseif loopMode == StreamRadioLib.PLAYBACK_LOOP_MODE_SONG then
		self:SetLoop(true)
	end

	self:MarkForUpdatePlaybackLoopMode()
end

function ENT:MarkForUpdatePlaybackLoopMode()
	self._callUpdatePlaybackLoopMode = true
end

function ENT:UpdatePlaybackLoopMode()
	self._callUpdatePlaybackLoopMode = nil

	local loopMode = self:GetPlaybackLoopMode()
	local GUI_Main = self.GUI_Main

	if IsValid(GUI_Main) then
		GUI_Main:UpdatePlaybackLoopMode(loopMode)
	end

	self.OnUpdatePlaybackLoopMode(loopMode)
end

function ENT:OnUpdatePlaybackLoopMode(loopMode)
	-- Override me
end

function ENT:GetMasterRadio()
	local master = self._MasterRadio

	if not IsValid(master) then
		return nil
	end

	return master
end

function ENT:SetMasterRadio(ent)
	if CLIENT then
		return
	end

	local id = 0

	if IsValid(ent) and ent.__IsRadio and ent ~= self then
		id = ent:EntIndex()
	end

	self:SetMasterRadioId(id)
end

function ENT:GetSuperMasterRadio()
	local master = self._SuperMasterRadio

	if not IsValid(master) then
		return nil
	end

	return master
end

function ENT:SetSuperMasterRadio(ent)
	if CLIENT then
		return
	end

	local id = 0

	if IsValid(ent) and ent.__IsRadio and ent ~= self then
		id = ent:EntIndex()
	end

	self:SetSuperMasterRadioId(id)
end

function ENT:PropagateMasterRadioChangeToConnected(oldMaster, newMaster)
	local requests = {}

	for i, v in ipairs(self:GetConnectedRadios()) do
		requests[v] = v
	end

	requests[self] = self

	if IsValid(oldMaster) then
		for i, v in ipairs(oldMaster:GetConnectedRadios()) do
			requests[v] = v
		end

		requests[oldMaster] = oldMaster
	end

	if IsValid(newMaster) then
		for i, v in ipairs(newMaster:GetConnectedRadios()) do
			requests[v] = v
		end

		requests[newMaster] = newMaster
	end

	for _, v in pairs(requests) do
		if not IsValid(v) then
			continue
		end

		v:RequestDeploySuperMasterRadio()
		v:RequestDeployConnectedRadios()
	end

	self:DeploySuperMasterRadio()
	self:RequestDeployConnectedRadios()
end

function ENT:OnMasterRadioChangeInternal(oldMaster, newMaster)
	if SERVER then
		self:PropagateMasterRadioChangeToConnected(oldMaster, newMaster)
	end

	self:OnMasterRadioChange(oldMaster, newMaster)
end

function ENT:OnSuperMasterRadioChangeInternal(oldMaster, newMaster)
	if SERVER then
		self:PropagateMasterRadioChangeToConnected(oldMaster, newMaster)
	end

	local hasNewMaster = false

	if IsValid(newMaster) then
		hasNewMaster = true
	end

	self._MasterChanged = true

	local GUI_Main = self.GUI_Main
	if IsValid(GUI_Main) then
		GUI_Main:SetSyncMode(hasNewMaster)
	end

	self:StopStreamInternal()
	self:OnSuperMasterRadioChange(oldMaster, newMaster)
end

function ENT:OnMasterRadioChange(oldMaster, newMaster)
	-- override me
end

function ENT:OnSuperMasterRadioChange(oldMaster, newMaster)
	-- override me
end

function ENT:HandleMasterRadioChange()
	local id = self:GetMasterRadioId() or 0
	local ent = nil

	if id > 0 then
		ent = ents.GetByIndex(id)

		if not IsValid(ent) or not ent.__IsRadio or ent == self then
			ent = nil
		end
	end

	local oldEnt = self._MasterRadio
	self._MasterRadio = ent

	if oldEnt ~= ent then
		self:OnMasterRadioChangeInternal(oldEnt, ent)
	end
end

function ENT:HandleSuperMasterRadioChange()
	local id = self:GetSuperMasterRadioId() or 0
	local ent = nil

	if id > 0 then
		ent = ents.GetByIndex(id)

		if not IsValid(ent) or not ent.__IsRadio or ent == self then
			ent = nil
		end
	end

	local oldEnt = self._SuperMasterRadio
	self._SuperMasterRadio = ent

	if oldEnt ~= ent then
		self:OnSuperMasterRadioChangeInternal(oldEnt, ent)
	end
end

local function FindOldestEntity(entList)
	local oldestEnt = nil
	local oldestTime = nil
	local oldestID = nil

	for _, ent in pairs(entList) do
		local creationTime = ent:GetCreationTime()
		local creationID = ent:GetCreationID()

		if not oldestTime or not oldestID or creationTime < oldestTime or (creationTime == oldestTime and creationID < oldestID) then
			oldestTime = creationTime
			oldestID = creationID
			oldestEnt = ent
		end
	end

	return oldestEnt
end

function ENT:CalcSuperMasterRadio()
	local curMaster = self

	local noDouble = {}
	local maxDepth = 128
	local useOldest = false

	for i = 0, maxDepth do
		if i >= maxDepth then
			useOldest = true
			break
		end

		if noDouble[curMaster] then
			useOldest = true
			break
		end

		noDouble[curMaster] = curMaster

		local nextMaster = curMaster:GetMasterRadio()

		if not nextMaster then
			break
		end

		if not nextMaster.__IsRadio then
			break
		end

		if nextMaster == curMaster then
			break
		end

		curMaster = nextMaster
	end

	if useOldest then
		curMaster = FindOldestEntity(noDouble)
	end

	if not curMaster then
		return nil
	end

	if not curMaster.__IsRadio then
		return nil
	end

	if curMaster == self then
		return nil
	end

	return curMaster
end

function ENT:DeploySuperMasterRadio()
	self._DeploySuperMasterRadio = nil

	local master = self:CalcSuperMasterRadio()
	self:SetSuperMasterRadio(master)
end

function ENT:RequestDeployConnectedRadios()
	self._DeployConnectedRadios = true
end

function ENT:RequestDeploySuperMasterRadio()
	self._DeploySuperMasterRadio = true
end

function ENT:GetConnectedRadios()
	local master = self:GetSuperMasterRadio()

	if master then
		return master._ConnectedRadios or {}
	end

	return self._ConnectedRadios or {}
end

function ENT:SetConnectedRadios(connectedRadios)
	self._DeployConnectedRadios = nil

	local tmp = {}
	self._ConnectedRadios = tmp

	local master = self:GetSuperMasterRadio() or self

	for _, v in pairs(connectedRadios) do
		if v == master then
			continue
		end

		tmp[#tmp + 1] = v
	end
end

function ENT:IsMutedForPlayer(ply)
	local muted = BaseClass.IsMutedForPlayer(self, ply)

	if not muted then
		return false
	end

	local connectedRadios = self:GetConnectedRadios()

	for i, v in ipairs(connectedRadios) do
		if not IsValid(v) then
			continue
		end

		if not v:IsMutedForPlayer(ply) then
			return false
		end
	end

	return true
end

function ENT:OnGUIShowCheck(ply)
	local master = self:GetSuperMasterRadio()
	if not master then
		return true
	end

	local masterStreamObj = master.StreamObj

	if masterStreamObj:HasError() then return true end
	if not masterStreamObj:IsStopMode() then return true end
	if masterStreamObj:GetURL() ~= "" then return true end

	if masterStreamObj:IsRunning() then return true end

	return false
end

function ENT:OnGUIInteractionCheck(ply, trace, userEntity)
	local master = self:GetSuperMasterRadio()
	if not master then return true end

	local masterStreamObj = master.StreamObj

	if masterStreamObj:HasError() then return true end
	if not masterStreamObj:IsStopMode() then return true end
	if masterStreamObj:GetURL() ~= "" then return true end

	if masterStreamObj:IsRunning() then return true end

	return false
end

function ENT:MasterRadioThink()
	self:HandleMasterRadioChange()
	self:HandleSuperMasterRadioChange()
end

function ENT:MasterRadioSyncThink()
	local master = self:GetSuperMasterRadio()
	if not IsValid(master) then
		return
	end

	local streamObj = self.StreamObj
	if not IsValid(streamObj) then
		return
	end

	local masterStreamObj = master.StreamObj
	if not IsValid(masterStreamObj) then
		return
	end

	self:SetPlaybackLoopMode(master:GetPlaybackLoopMode())

	local changed = false

	if self._MasterChanged then
		changed = true
	end

	self._MasterChanged = nil

	local name = masterStreamObj:GetStreamName()
	local url = masterStreamObj:GetURL()
	local playingstate = masterStreamObj:GetPlayingState()

	if name ~= streamObj:GetStreamName() then
		streamObj:SetStreamName(name)
		changed = true
	end

	if url ~= streamObj:GetURL() or changed then
		streamObj:SetURL(url)
		streamObj:Update()
		changed = true
	end

	streamObj:SetPlayingState(playingstate)

	local GUI_Main = self.GUI_Main

	if changed and IsValid(GUI_Main) then
		GUI_Main:SetSyncMode(true)

		GUI_Main:EnablePlaylist(false)
		GUI_Main:Play(name, url)
	end

	if SERVER then
		if changed then
			self._lastMasterTime = nil
		end

		local targettime = masterStreamObj:GetMasterTime()
		local tickInterval = engine.TickInterval()

		local lastTargetTime = self._lastMasterTime;
		self._lastMasterTime = targettime

		local masterDelta = nil
		if lastTargetTime then
			masterDelta = math.abs(targettime - lastTargetTime)
		end

		local maxThisDelta = tickInterval * 2
		local maxMasterDelta = tickInterval * 4
		local realTime = RealTime()

		if changed or (self._trySetTimeAgain and realTime > self._trySetTimeAgain) or (not masterDelta or masterDelta > maxMasterDelta) then
			streamObj:SetTime(targettime, true)

			local thisCurtime = streamObj:GetMasterTime()
			local thisDelta = math.abs(thisCurtime - targettime)

			if thisDelta > maxThisDelta then
				self._trySetTimeAgain = realTime + tickInterval * 8
			else
				self._trySetTimeAgain = nil
			end
		end
	end
end

function ENT:PlaybackLoopModeThink()
	if not self._callUpdatePlaybackLoopMode then
		return
	end

	self:UpdatePlaybackLoopMode()
end

function ENT:PanelThink()
	local GUI_Main = self.GUI_Main

	if not IsValid(GUI_Main) then
		return
	end

	local GUI_Main_Browser = GUI_Main.Browser
	if not IsValid(GUI_Main_Browser) then
		return
	end

	local ToolButton = GUI_Main_Browser.ToolButton
	local WireButton = GUI_Main_Browser.WireButton

	if IsValid(ToolButton) then
		local hasTool = self:GetToolMode()
		ToolButton:SetEnabled(hasTool)
	end

	if IsValid(WireButton) then
		local hasWire = self:GetWireMode()
		WireButton:SetEnabled(hasWire)
	end
end

function ENT:OnToolButtonClick()
	local hasTool = self:GetToolMode()
	if not hasTool then return end
	if not self.OnToolMode then return end

	self:OnToolMode()
end

function ENT:OnWireButtonClick()
	local hasWire = self:GetWireMode()
	if not hasWire then return end
	if not g_isWiremodLoaded then return end
	if not self.OnWireMode then return end

	self:OnWireMode()
end

function ENT:StreamStopAnimModel()
	if not self.AnimStopped then
		if CLIENT then
			self:CallModelFunction("Speaker")
			self:CallModelFunction("Beat")
			self:CallModelFunction("FFT")
			self:CallModelFunction("SoundLevel")
		end

		self:CallModelFunction("AnimReset")
	end

	self.AnimStopped = true
end

function ENT:OnGUISetup(...)
	BaseClass.OnGUISetup(self, ...)

	local GUI_Main = self.GUI_Main

	if not IsValid(GUI_Main) then
		return
	end

	GUI_Main.OnPlaybackLoopModeChange = function(this, newLoopMode)
		if not IsValid(self) then return end
		self:SetPlaybackLoopMode(newLoopMode)
	end

	self:MarkForUpdatePlaybackLoopMode()
end

function ENT:OnModelSetup()
	self.AnimStopped = nil
	self:StreamStopAnimModel()
end

function ENT:OnRemoveShared()
end
