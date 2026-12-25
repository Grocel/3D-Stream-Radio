local StreamRadioLib = StreamRadioLib
local LIB = StreamRadioLib:NewLib("Net")

local LIBHook = nil
local LIBUtil = nil
local LIBPrint = nil

local g_addonprefix = "3DStreamRadio/"
local g_maxIdentifierLen = 44

local g_identifierById = {}
local g_identifierByString = {}
local g_identifierBits = 8

local g_entityBits = MAX_EDICT_BITS

local g_receiversQueuesNextPoll = 0
local g_receiversQueuesMaxSize = 1024
local g_receiversQueuesMaxLiveTime = 3600
local g_receiversQueues = {}

local function hashToBin(str)
	str = string.gsub(str, "..", function(cc)
		local c = tonumber(cc, 16)

		if c == 0 then
			-- avoid zero termination
			return "\\0"
		end

		return string.char(c)
	end)

	return str
end

function LIB.Hash(str)
	local hash = StreamRadioLib.Util.Hash(str)
	hash = hashToBin(hash)

	return hash
end

function LIB.Receive(name, ...)
	name = LIB.TransformNWIdentifier(name)
	return net.Receive(name, ...)
end

function LIB.Start(name, ...)
	name = LIB.TransformNWIdentifier(name)
	return net.Start(name, ...)
end

local function onReceiveDalayedInternal(networkName, len, ply)
	local receiversQueue = g_receiversQueues[networkName]
	if not receiversQueue then
		return
	end

	local liveTime = receiversQueue.liveTime
	local maxSize = receiversQueue.maxSize

	local buffer = receiversQueue.buffer or {}
	receiversQueue.buffer = buffer

	local size = #buffer
	if size >= maxSize then
		local playerString = LIBPrint.GetPlayerString(ply)

		if playerString ~= "" then
			playerString = string.format(" (Player: %s)", playerString)
		end

		-- In case some one overflows the buffer, make it more visible as an error
		LIBUtil.ErrorNoHaltWithStack(
			string.format(
				"LIBNet.ReceiveDalayed: Buffer overflow in '%s', size larger than %d.%s",
				networkName,
				maxSize,
				playerString
			)
		)

		return
	end

	local bufferItem = {}
	buffer[size + 1] = bufferItem

	bufferItem.expires = CurTime() + liveTime

	local dataReceiverCallback = receiversQueue.dataReceiverCallback
	local data = nil

	if dataReceiverCallback then
		local status, result = LIBUtil.CatchAndErrorNoHaltWithStack(dataReceiverCallback, len, ply)

		if status then
			data = result
		end
	end

	bufferItem.data = data
	bufferItem.len = len
	bufferItem.ply = ply
end

function LIB.ReceiveDalayed(networkName, params)
	local networkName = tostring(networkName or "")
	if networkName == "" then
		error("No networkName set.")
		return
	end

	if not params then
		error("No params set.")
		return
	end

	local callback = params.callback
	if not callback then
		error("No params.callback set.")
		return
	end

	local dataReceiverCallback = params.dataReceiverCallback
	local conditionCallback = params.conditionCallback
	local maxSize = math.Clamp(tonumber(params.maxSize or 0) or 0, 0, g_receiversQueuesMaxSize)
	local liveTime = math.Clamp(tonumber(params.liveTime or 0) or 0, 0, g_receiversQueuesMaxLiveTime)

	if maxSize == 0 then
		maxSize = g_receiversQueuesMaxSize
	end

	if liveTime == 0 then
		liveTime = g_receiversQueuesMaxLiveTime
	end

	local receiversQueue = g_receiversQueues[networkName] or {}
	g_receiversQueues[networkName] = receiversQueue

	receiversQueue.networkName = networkName

	receiversQueue.callback = callback
	receiversQueue.dataReceiverCallback = dataReceiverCallback
	receiversQueue.conditionCallback = conditionCallback

	receiversQueue.liveTime = liveTime
	receiversQueue.maxSize = maxSize

	local onReceiveDalayed = function(len, ply)
		onReceiveDalayedInternal(networkName, len, ply)
		LIB.PollReceiveQueue()
	end

	return LIB.Receive(networkName, onReceiveDalayed)
end

function LIB.PollReceiveQueue()
	local now = CurTime()

	for networkName, receiversQueue in pairs(g_receiversQueues) do
		local bufferEmpty = true

		local conditionCallback = receiversQueue.conditionCallback
		local callback = receiversQueue.callback
		local buffer = receiversQueue.buffer

		if buffer and callback then
			for i, bufferItem in ipairs(buffer) do
				local expires = bufferItem.expires
				local data = bufferItem.data
				local len = bufferItem.len
				local ply = bufferItem.ply

				if not conditionCallback then
					LIBUtil.CatchAndErrorNoHaltWithStack(callback, data, len, ply)
					bufferItem.remove = true
				else
					local status, result = LIBUtil.CatchAndErrorNoHaltWithStack(conditionCallback, data, len, ply)

					if not status then
						bufferItem.remove = true
					elseif result then
						LIBUtil.CatchAndErrorNoHaltWithStack(callback, data, len, ply)
						bufferItem.remove = true
					end
				end

				if expires < now then
					bufferItem.remove = true
				end

				if not bufferItem.remove then
					bufferEmpty = false
				end
			end
		end

		if bufferEmpty then
			receiversQueue.buffer = nil
			receiversQueue[networkName] = nil
		else
			local newbuffer = {}

			for i, bufferItem in ipairs(buffer) do
				if not bufferItem.remove then
					newbuffer[#newbuffer + 1] = bufferItem
				end
			end

			receiversQueue.buffer = newbuffer
		end
	end
end

function LIB.WriteIdentifier(identifier)
	local identifierId = LIB.ValidateIdentifier(identifier) or 0
	net.WriteUInt(identifierId, g_identifierBits)
end

function LIB.ReadIdentifier()
	local identifierId = net.ReadUInt(g_identifierBits) or 0
	local identifier = LIB.GetIdentifierString(identifierId)

	return identifier
end

function LIB.WriteHash(hash)
	net.WriteString(hash or "")
end

function LIB.ReadHash()
	local hash = net.ReadString() or ""
	return hash
end

function LIB.WriteListEntry(text, iconid)
	net.WriteString(text or "")
	net.WriteInt(iconid or -1, 16)
end

function LIB.ReadListEntry()
	local text = net.ReadString() or ""
	local iconid = net.ReadInt(16) or -1

	return text, iconid
end

function LIB.WriteList(data)
	net.WriteUInt(#data, 16)

	for i, v in ipairs(data) do
		LIB.WriteListEntry(v.text, v.icon)
	end
end

function LIB.ReadList()
	local count = net.ReadUInt(16)
	local data = {}

	for index = 1, count do
		local text, icon = LIB.ReadListEntry()

		data[index] = {
			text = text,
			icon = icon,
		}
	end

	return data
end

function LIB.WriteEntityIdx(id)
	net.WriteUInt(id, g_entityBits)
end

function LIB.WriteEntity(ent)
	local id = 0

	if IsValid(ent) then
		id = ent:EntIndex()
	end

	LIB.WriteEntityIdx(id)
end

function LIB.ReadEntityIdx()
	local id = net.ReadUInt(g_entityBits) or 0
	return id
end

function LIB.ReadEntity()
	local id = LIB.ReadEntityIdx()
	local ent = ents.GetByIndex(id)

	return ent
end

function LIB.TransformNWIdentifier(str)
	str = tostring(str or "")
	assert(str ~= "", "identifier is empty")

	str = g_addonprefix .. str

	local strLen = #str
	assert(strLen < g_maxIdentifierLen, "identifier '" .. str .. "' must shorter than " .. g_maxIdentifierLen .. " chars, got " .. strLen .. " chars")

	return str
end

function LIB.UntransformNWIdentifier(str)
	str = tostring(str or "")
	assert(str ~= "", "identifier is empty")

	local strLen = #str
	assert(strLen < g_maxIdentifierLen, "identifier '" .. str .. "' must shorter than " .. g_maxIdentifierLen .. " chars, got " .. strLen .. " chars")

	str = string.gsub(str, "^" .. string.PatternSafe(g_addonprefix), "", 1)
	return str
end

function LIB.AddNetworkStringRaw(str)
	if not SERVER then
		return
	end

	str = tostring(str or "")
	assert(str ~= "", "identifier is empty")

	local strLen = #str
	assert(strLen < g_maxIdentifierLen, "identifier '" .. str .. "' must shorter than " .. g_maxIdentifierLen .. " chars, got " .. strLen .. " chars")

	local currentId = util.NetworkStringToID(str) or 0

	if CLIENT then
		return currentId
	end

	if currentId ~= 0 then
		return currentId
	end

	util.AddNetworkString(str)

	local newId = util.NetworkStringToID(str) or 0
	assert(newId ~= 0, "Could not add network string for '" .. str .. "'! Is network string table is full?")
	assert(util.NetworkIDToString(newId) == str, "Could not add network string at ID '" .. newId .. "' for '" .. newId .. "'! Is network string table is full?")

	return newId
end

function LIB.AddNetworkString(str)
	if not SERVER then
		return
	end

	str = LIB.TransformNWIdentifier(str)

	local id = LIB.AddNetworkStringRaw(str)
	return id
end

function LIB.GetIdentifierString(id)
	id = tonumber(id or 0) or 0
	if id == 0 then
		return nil
	end

	local str = g_identifierById[id]
	if not str then
		return nil
	end

	return str
end

function LIB.GetIdentifierId(str)
	str = tostring(str or "")
	if str == "" then
		return nil
	end

	local id = g_identifierByString[str]
	if not id then
		return nil
	end

	return id
end

function LIB.AddIdentifier(str)
	str = tostring(str or "")
	if str == "" then
		return
	end

	local id = #g_identifierById + 1
	g_identifierById[id] = str
	g_identifierByString[str] = id
end

function LIB.ValidateIdentifier(identifier)
	local id = nil
	local str = nil

	if isstring(identifier) then
		id = LIB.GetIdentifierId(identifier)
		str = identifier

		if not id then
			LIBUtil.ErrorNoHaltWithStack(
				string.format("LIBNet.ValidateIdentifier: Identifier string '%s' was not added yet.", identifier)
			)

			id = nil
			str = nil
		end
	elseif isnumber(identifier) then
		id = identifier
		str = LIB.GetIdentifierString(identifier)

		if not str then
			LIBUtil.ErrorNoHaltWithStack(
				string.format("LIBNet.ValidateIdentifier: Identifier id '%d' was not added yet.", identifier)
			)

			id = nil
			str = nil
		end
	end

	return id, str
end

function StreamRadioLib.NetSendEditorError( path, code )
	if ( not path ) then return end
	if ( not code ) then return end

	net.WriteString( path )
	net.WriteUInt( code, 8 )
end

function StreamRadioLib.NetReceiveEditorError( )
	local path = net.ReadString( ) or ""
	local code = net.ReadUInt( 8 ) or StreamRadioLib.EDITOR_ERROR_UNKNOWN

	return path, code
end

function StreamRadioLib.NetSendFileEditor( path, name, format, parentpath )
	if ( not path ) then return end
	if ( not name ) then return end
	if ( not format ) then return end
	if ( not parentpath ) then return end

	net.WriteString( path )
	net.WriteString( name )
	net.WriteString( parentpath )
	net.WriteUInt( format, 8 )
end

function StreamRadioLib.NetReceiveFileEditor( )
	local path = net.ReadString( ) or ""
	local name = net.ReadString( ) or ""
	local parentpath = net.ReadString( ) or ""
	local format = net.ReadUInt( 8 ) or StreamRadioLib.TYPE_FOLDER

	return path, name, format, parentpath
end

function StreamRadioLib.NetSendPlaylistEditor( url, name, parentpath )
	if ( not url ) then return end
	if ( not name ) then return end
	if ( not parentpath ) then return end

	net.WriteString( name )
	net.WriteString( url )
	net.WriteString( parentpath )
end

function StreamRadioLib.NetReceivePlaylistEditor( )
	local name = net.ReadString( ) or ""
	local url = net.ReadString( ) or ""
	local parentpath = net.ReadString( ) or ""

	return url, name, parentpath
end

local function networkStaticAddonStates()
	LIB.AddNetworkString("StaticState")

	if SERVER then
		LIBHook.Add("PlayerInitialSpawn", "StaticState", function(ply)
			if not IsValid(ply) then
				return
			end

			LIB.Start("StaticState")
				net.WriteBool(StreamRadioLib.Bass.IsInstalledOnServer())
			net.Send(ply)
		end)
	else
		LIB.Receive("StaticState", function()
			StreamRadioLib.Bass.g_IsInstalledOnServer = net.ReadBool()
		end)
	end
end

local function addNetworkIdentifiers()
	-- Network channel identifiers
	LIB.AddIdentifier("net_skin")
	LIB.AddIdentifier("net_skinrequest")
	LIB.AddIdentifier("net_skintoserver")

	LIB.AddIdentifier("net_clientstate")

	LIB.AddIdentifier("net_data")
	LIB.AddIdentifier("net_datarequest")

	LIB.AddIdentifier("net_streamreset_on_cl")
	LIB.AddIdentifier("net_streamreset_on_sv")

	-- Class name identifiers
	LIB.AddIdentifier("skin_controller")
	LIB.AddIdentifier("ui/radio/gui_player")
	LIB.AddIdentifier("ui/radio/list_playlists")
	LIB.AddIdentifier("ui/radio/list_playlistview")

	-- Object name identifiers
	LIB.AddIdentifier("stream")
	LIB.AddIdentifier("gui/skin")
	LIB.AddIdentifier("gui/main/player")
	LIB.AddIdentifier("gui/main/browser/list-playlists")
	LIB.AddIdentifier("gui/main/browser/list-playlistview")
end

function LIB.Load()
	LIBHook = StreamRadioLib.Hook
	LIBUtil = StreamRadioLib.Util
	LIBPrint = StreamRadioLib.Print

	networkStaticAddonStates()
	addNetworkIdentifiers()

	LIBHook.Add("Tick", "NetPollReceiveQueue", function()
		local now = CurTime()

		if g_receiversQueuesNextPoll < now then
			LIB.PollReceiveQueue()
			g_receiversQueuesNextPoll = now + 0.25
		end
	end)
end

return true

