local StreamRadioLib = StreamRadioLib

if not istable(CLASS) then
	StreamRadioLib.ReloadClasses()
	return
end

local LIBNet = StreamRadioLib.Net
local LIBUtil = StreamRadioLib.Util

local emptyTableSafe = LIBUtil.EmptyTableSafe

local BASE = CLASS:GetBaseClass()

local g_listcache = StreamRadioLib.Util.CreateCacheArray(256)

StreamRadioLib.Hook.Add("PostCleanupMap", "reset_cache_list", function()
	g_listcache:Empty()
end)

local g_grid_bits = 4
local g_grid_max = bit.lshift(1, g_grid_bits) - 1
local g_grid_y_offset = g_grid_bits

CLASS.NetDataSenders.net_data = function(thisObj, data)
	local data = thisObj.Data
	local hash = thisObj:GetHashFromData(data)

	LIBNet.WriteList(data)
	LIBNet.WriteHash(hash)
end

CLASS.NetDataReceivers.net_data = function(thisClass, len, ply)
	local listData = LIBNet.ReadList()
	local listHash = LIBNet.ReadHash()

	local data = {
		listData = listData,
		listHash = listHash,
	}

	return data
end

function CLASS:Create()
	BASE.Create(self)

	self.ScrollBar = self:AddPanelByClassname("scrollbar", true)
	self.ScrollBar:SetName("scrollbar")
	self.ScrollBar:SetSkinIdentifyer("scrollbar")
	self.ScrollBar:SetSize(30, 30)
	self.ScrollBar:SetHorizontal(false)

	self.ScrollBar.OnScroll = function()
		self:UpdateButtons()
	end

	self.Hash = self:CreateListener({
		value = "",
	}, function(this, k, v, oldv)
		self:SetNetworkValue("Hash", v)

		if SERVER then return end
		self:NetworkButtons()
	end)

	self.Buttons = {}
	self.Data = {}
	self.IconIDs = {}
	self.NetworkPlayerList = {}

	self.Layout.ListSize = Vector(2, 6, 0)

	self.Layout = self.Layout + function(this, k, v)
		if k == "ListSize" then
			v.x = math.Clamp(v.x, 0, g_grid_max)
			v.y = math.Clamp(v.y, 0, g_grid_max)

			if self.Layout.ListSize ~= v then
				self.Layout.ListSize = v
				return
			end

			self:RecreateButtons()
			self:SetNetworkListSize(v)
		end

		if k == "Margin" then
			self:UpdateButtons()
		end

		if k == "Visible" then
			if v then
				self:NetworkButtons()
			end
		end
	end

	self.ScrollBar.Scroll = self.ScrollBar.Scroll + function(this, k, v)
		if k == "IsHorizontal" then
			self:InvalidateLayout()
			self:UpdateButtons()
		end
	end

	self.Size = self.Size + function(this, k, v)
		self:UpdateButtons()
	end

	self:RecreateButtons()

	if CLIENT then
		self:NetReceive("net_data", function(this, id, data, len, ply)
			local listData = data.listData
			local listHash = data.listHash

			-- Store the result of our request for later use
			g_listcache:Set(listHash, listData)
			self:SetData(listData)
		end)
	else
		self:NetReceive("net_datarequest", function(this, id, data, len, ply)
			self.NetworkPlayerList[ply] = ply

			self:NetworkButtons()
		end)
	end
end

function CLASS:PerformLayout(...)
	BASE.PerformLayout(self, ...)

	local scrollbar = self.ScrollBar

	if not IsValid(scrollbar) then
		return
	end

	local ishorizontal = self:GetHorizontal()
	local w, h = self:GetClientSize()

	if ishorizontal then
		local barwidth = scrollbar:GetHeight()
		scrollbar:SetSize(w, barwidth)
		scrollbar:SetPos(0, h - barwidth)
	else
		local barwidth = scrollbar:GetWidth()
		scrollbar:SetSize(barwidth, h)
		scrollbar:SetPos(w - barwidth, 0)
	end
end

function CLASS:ClearButtons()
	for k, v in pairs(self.Buttons or {}) do
		if not v then
			continue
		end

		v:Remove()
	end

	self.Buttons = {}

	local scrollbar = self.ScrollBar
	if IsValid(scrollbar) then
		scrollbar:SetVisible(false)
	end
end

function CLASS:GetButton(buttonindex)
	if not self.Buttons then
		return nil
	end

	return self.Buttons[buttonindex]
end

function CLASS:GetOrCreateButton(buttonindex)
	self.Buttons = self.Buttons or {}
	local button = self.Buttons[buttonindex]

	if not IsValid(button) then
		button = self:AddPanelByClassname("button", true)
		button:SetName("button" .. buttonindex)
		button:SetSkinIdentifyer("button")

		self:CallHook("OnItemCreate", button, buttonindex)
		self.Buttons[buttonindex] = button
	end

	return button
end

function CLASS:RecreateButtons()
	self:ClearButtons()
	self:UpdateButtons()
end

function CLASS:UpdateButtons()
	self:QueueCall("UpdateButtonsInternal")
end

function CLASS:NetworkButtons()
	self:QueueCall("NetworkButtonsInternal")
end

function CLASS:NetworkButtonsInternal()
	if not self:IsVisible() then
		return
	end

	if CLIENT then
		local hash = self:GetHash()

		if hash ~= "" then
			local cache = g_listcache:Get(hash)

			if cache then
				self:SetData(cache)
				return
			end
		end

		self:NetSend("net_datarequest")
		return
	end

	self:NetSendToPlayers("net_data", self.NetworkPlayerList)

	emptyTableSafe(self.NetworkPlayerList)
end

function CLASS:UpdateButtonsInternal()
	local scrollbar = self.ScrollBar
	local data = self.Data or {}

	local ListSize = self.Layout.ListSize
	local ListSizeX = ListSize.x
	local ListSizeY = ListSize.y

	self:CalcHash()

	if not IsValid(scrollbar) then
		self:ClearButtons()
		return
	end

	if ListSizeX <= 0 then
		self:ClearButtons()
		return
	end

	if ListSizeY <= 0 then
		self:ClearButtons()
		return
	end

	local ListLength = #data

	if ListLength <= 0 then
		self:ClearButtons()
		return
	end

	local ishorizontal = scrollbar:GetHorizontal()
	local listviewsize = ListSizeX * ListSizeY
	local startindex = 0
	local scroll = 0
	local maxscroll = 0
	local barwidth = 0

	local w, h = self:GetClientSize()
	local margin = self:GetMargin()

	local buttonarea_w = w
	local buttonarea_h = h

	if ishorizontal then
		maxscroll = ListLength / ListSizeY - ListSizeX
		maxscroll = math.ceil(maxscroll)

		scrollbar:SetMaxScroll(maxscroll)
		scroll = scrollbar:GetScroll()

		startindex = listviewsize / ListSizeX * scroll
		barwidth = scrollbar:GetHeight() + margin
		buttonarea_h = buttonarea_h - barwidth
	else
		maxscroll = ListLength / ListSizeX - ListSizeY
		maxscroll = math.ceil(maxscroll)

		scrollbar:SetMaxScroll(maxscroll)
		scroll = scrollbar:GetScroll()

		startindex = listviewsize / ListSizeY * scroll
		barwidth = scrollbar:GetWidth() + margin
		buttonarea_w = buttonarea_w - barwidth
	end

	local hasscrollbar = scrollbar:GetMaxScroll() > 0
	scrollbar:SetVisible(hasscrollbar)

	if not hasscrollbar then
		if ishorizontal then
			barwidth = scrollbar:GetHeight() + margin
			buttonarea_h = buttonarea_h + barwidth
		else
			barwidth = scrollbar:GetWidth() + margin
			buttonarea_w = buttonarea_w + barwidth
		end
	end

	local endindex = startindex + listviewsize
	local buttonindex = 0

	local buttonsize_w = (buttonarea_w - (margin * (ListSizeX - 1))) / ListSizeX
	local buttonsize_h = (buttonarea_h - (margin * (ListSizeY - 1))) / ListSizeY

	for i = startindex + 1, endindex do
		local buttonposindex = buttonindex
		buttonindex = buttonindex + 1

		local button = self:GetOrCreateButton(buttonindex)
		if not IsValid(button) then
			continue
		end

		local v = data[i] or {}

		local text = v.text or ""
		local icon = v.icon or -1
		local value = v.value
		local hasdata = text ~= "" or value ~= nil

		if not hasdata then
			button:Remove()
			continue
		end

		local ListX = 0
		local ListY = 0

		if ishorizontal then
			ListX = buttonposindex % ListSizeY
			ListY = buttonposindex / ListSizeY
		else
			ListX = buttonposindex % ListSizeX
			ListY = buttonposindex / ListSizeX
		end

		ListX = math.floor(ListX)
		ListY = math.floor(ListY)

		button:SetText(text)
		button:SetIcon(self:GetIDIcon(icon))
		button:SetAlign(TEXT_ALIGN_RIGHT)
		button:SetTextAlign(TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		button:SetSize(buttonsize_w, buttonsize_h)

		local buttonsizemargin_w = buttonsize_w + margin
		local buttonsizemargin_h = buttonsize_h + margin

		if ishorizontal then
			button:SetPos(buttonsizemargin_w * ListY, buttonsizemargin_h * ListX)
		else
			button:SetPos(buttonsizemargin_w * ListX, buttonsizemargin_h * ListY)
		end

		button._listvaluedata = v

		button.DoClick = function(this)
			self:CallHook("OnItemClickInternal", this, value, buttonindex, ListX, ListY, i)
			self:CallHook("OnItemClick", this, value, buttonindex, ListX, ListY, i)
		end

		self:CallHook("OnItemUpdate", button, value, buttonindex, ListX, ListY, i)
	end
end

function CLASS:GetHashFromData(data)
	data = data or {}
	local datastring = {}

	for i, v in ipairs(data) do
		local text = v.text or ""
		local icon = v.icon or -1

		table.insert(datastring, string.format("{[%s][%d][%d]}", text, icon, i))
	end

	table.insert(datastring, string.format("[%d]", #data))
	datastring = table.concat(datastring, "\n")

	local hash = LIBNet.Hash(datastring)
	return hash
end

function CLASS:CalcHash()
	if CLIENT then return end
	if not self.Network.Active then return end

	local hash = self:GetHashFromData(self.Data)
	self.Hash.value = hash or ""
end

function CLASS:SetData(data)
	emptyTableSafe(self.Data)

	for k, v in pairs(data or {}) do
		self:AddData(v, true)
	end

	self:UpdateButtons()
end

function CLASS:AddData(data, noupdate)
	local v = {
		text = data.text or "",
		value = data.value,
		icon = data.icon or -1,
	}

	table.insert(self.Data, v)

	if not noupdate then
		self:UpdateButtons()
	end
end

function CLASS:UpdateData(index, data, noupdate)
	if not self.Data then return end
	if not self.Data[index] then return end

	self.Data[index] = {
		text = data.text or "",
		value = data.value,
		icon = data.icon or -1,
	}

	if not noupdate then
		self:UpdateButtons()
	end
end

function CLASS:ClearData()
	emptyTableSafe(self.Data)
	self:RecreateButtons()
end

function CLASS:SetHorizontal(horizontal)
	self.ScrollBar:SetHorizontal(horizontal or false)
end

function CLASS:GetHorizontal()
	return self.ScrollBar:GetHorizontal()
end

function CLASS:GetScrollBar()
	return self.ScrollBar
end

function CLASS:ForEachButton(func, ...)
	self:ForEachChild(function(this, panel)
		if panel == self.ScrollBar then return end
		func(this, panel)
	end, ...)
end

function CLASS:SetGridSize(x, y)
	x = math.floor(x or 0)
	x = math.max(x, 0)
	x = math.min(x, g_grid_max)

	y = math.floor(y or 0)
	y = math.max(y, 0)
	y = math.min(y, g_grid_max)

	self.Layout.ListSize = Vector(x, y, 0)
end

function CLASS:GetGridSize()
	local size = self.Layout.ListSize

	if not size then
		return 0, 0
	end

	return size.x, size.y
end

function CLASS:GetMaxButtonCount()
	local x, y = self:GetGridSize()
	return x * y
end

function CLASS:SetNetworkListSize(vec)
	local xBits = math.floor(vec.x)
	xBits = bit.band(xBits, g_grid_max)

	local yBits = math.floor(vec.y)
	yBits = bit.band(yBits, g_grid_max)
	yBits = bit.lshift(yBits, g_grid_y_offset)

	local listSizeBits = bit.bor(xBits, yBits)

	self:SetNetworkValue("ListSize", listSizeBits)
end

function CLASS:ActivateNetworkedMode()
	BASE.ActivateNetworkedMode(self)
	self.ScrollBar:ActivateNetworkedMode()

	if SERVER then
		self:SetNetworkListSize(self.Layout.ListSize)
		self:CalcHash()
		return
	end

	self:SetNetworkValueCallback("ListSize", function(this, nwkey, oldvar, newvar)
		local x = bit.band(newvar, g_grid_max)
		local y = bit.band(bit.rshift(newvar, g_grid_y_offset), g_grid_max)

		self:SetGridSize(x, y)
	end)

	self:SetNetworkValueCallback("Hash", function(this, nwkey, oldvar, newvar)
		self.Hash.value = newvar or ""
	end)

	local size = self:GetNetworkValue("ListSize", 0)

	local x = bit.band(size, g_grid_max)
	local y = bit.band(bit.rshift(size, g_grid_y_offset), g_grid_max)

	self:SetGridSize(x, y)

	local hash = self:GetNetworkValue("Hash", "")
	self.Hash.value = hash

	self:NetworkButtons()
	self:UpdateButtons()
end

function CLASS:SetIDIcon(ID, icon)
	ID = ID or -1
	if ID < 0 then return end

	self.IconIDs[ID] = icon or ID
	self:UpdateButtons()
end

function CLASS:GetIDIcon(ID)
	ID = ID or -1
	if ID < 0 then return end

	return self.IconIDs[ID]
end

function CLASS:GetHash()
	local curhash = self.Hash.value or ""

	if CLIENT and self.Network.Active then
		curhash = self:GetNetworkValue("Hash", "")
	end

	return curhash
end

function CLASS:OnModelSetup(setup)
	BASE.OnModelSetup(self, setup)

	if setup.gridsize then
		local s = setup.gridsize
		local w = s.width or s.w or s.x or s[1] or 0
		local h = s.height or s.h or s.y or s[2] or 0

		self:SetGridSize(w, h)
	end
end

return true

