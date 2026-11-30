local _, ns = ...

--------------------------------------------------------------------------------
-- Bounties to pay, at the mailbox
--
-- The game moves no gold for an addon: sending gold takes the player's click
-- and the game's confirmation. At the mailbox, a box beside the mail window
-- lists what the character owes for the bounties; "Fill in the mail" puts
-- the beneficiary, a subject and the amount into the game's send form, and
-- the player clicks Send. When the game says the mail went (MAIL_SEND_SUCCESS)
-- the payment is written in the payer's journal (Y1). A payment that comes
-- in, a mail whose subject carries the tag and some gold from a member who
-- owes the character, is written in the receiver's journal (R1), once.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local Identity = ns.Identity
local Bounty = ns.Bounty
local L = ns.L

local Mailbox = {}
ns.Mailbox = Mailbox

Mailbox.TAG = "[KBS]"
local ROWS = 6
local SENT_WINDOW = 60            -- a send the game confirms this late is not ours any more
local KEEP_MAILS = 200

local box
local lastSend                    -- what the player sent last, from the hook on SendMail
local testDebt                    -- the Tests panel's invented debt, toward a name chosen

local function NameOf(tail)
	return ns.UI and ns.UI.NameOfTail and ns.UI.NameOfTail(tail) or tail
end

local function Money(copper)
	return ns.UI and ns.UI.Money and ns.UI.Money(copper) or tostring(copper)
end

-- The Tests panel: an invented debt of one silver toward the character in
-- target (one of the player's own, or a member). The real mail is filled in;
-- sending it stays the player's choice, and is noted as a test, nothing
-- written.
function Mailbox.TestDebt(name)
	if type(name) ~= "string" or name == "" then
		local target = Util.Get(UnitIsPlayer, "target") == true and Util.Get(GetUnitName, "target", true) or nil
		name = type(target) == "string" and target ~= Util.SECRET and target or nil
	end
	if not name or Identity.IsMe(name) then
		ns.Print(L.TEST_PAY_TARGET)
		return nil
	end
	testDebt = {
		from = Identity.me.tail, toName = name, copper = 100, paid = 0, received = 0, test = true,
		claim = { t = Util.Now(), demo = true, bounty = { name = L.TEST_PAY_BOUNTY } },
	}
	ns.Print(L.TEST_PAY_READY:format(name))
	if box and box:IsShown() then Mailbox.Refresh() end
	return testDebt
end

-- What the character played owes now, the oldest first.
function Mailbox.ToPay()
	local list = {}
	if testDebt and testDebt.paid < testDebt.copper then list[#list + 1] = testDebt end
	local owes = Bounty.Debts(Identity.me.tail)
	for _, debt in ipairs(owes) do
		local status = Bounty.DebtStatus(debt)
		if (status == "owed" or status == "unpaid") and debt.copper > debt.paid then list[#list + 1] = debt end
	end
	table.sort(list, function(a, b)
		if (a.test == true) ~= (b.test == true) then return a.test == true end
		if a.claim.t ~= b.claim.t then return a.claim.t < b.claim.t end
		return a.to < b.to
	end)
	return list
end

local function SetText(region, text)
	if type(region) == "table" and Util.Fn(region.SetText) then pcall(region.SetText, region, text) end
end

-- Puts one debt into the game's send form: whom, what, how much. The
-- player clicks Send; nothing goes without it.
function Mailbox.Prepare(debt)
	if not debt then return false end
	local name = debt.toName or NameOf(debt.to)
	local subject = L.BOUNTY_MAIL_SUBJECT:format(debt.claim.bounty.name or "?")
	local copper = debt.copper - debt.paid
	if Util.Fn(MailFrameTab_OnClick) and type(MailFrameTab2) == "table" then pcall(MailFrameTab_OnClick, MailFrameTab2, 2) end
	SetText(SendMailNameEditBox, name)
	SetText(SendMailSubjectEditBox, subject)
	if type(SendMailMoney) == "table" and Util.Fn(MoneyInputFrame_SetCopper) then pcall(MoneyInputFrame_SetCopper, SendMailMoney, copper) end
	ns.Count("mailbox.prepared")
	return true, name, subject, copper
end

-- The game took a mail: when it was a bounty payment to someone owed, the
-- payer's journal says so.
function Mailbox.OnSent(recipient, subject, copper)
	if type(recipient) ~= "string" or type(subject) ~= "string" or type(copper) ~= "number" or copper <= 0 then return nil end
	if subject:sub(1, #Mailbox.TAG) ~= Mailbox.TAG then return nil end
	local canon = Identity.Canon(recipient)
	if testDebt and testDebt.paid < testDebt.copper and Identity.Canon(testDebt.toName) == canon then
		testDebt.paid = math.min(copper, testDebt.copper)
		ns.Print(L.TEST_PAY_DONE:format(Money(testDebt.paid), testDebt.toName))
		ns.Count("mailbox.testPaid")
		return testDebt
	end
	for _, debt in ipairs(Mailbox.ToPay()) do
		if Identity.Canon(NameOf(debt.to)) == canon and subject:find(debt.claim.bounty.name or "\0", 1, true) then
			local amount = math.min(copper, debt.copper - debt.paid)
			if Bounty.Paid(debt, amount, "m") then
				ns.Print(L.BOUNTY_MAIL_SENT:format(Money(amount), NameOf(debt.to)))
				ns.Count("mailbox.paid")
				return debt
			end
		end
	end
	return nil
end

local function Seen()
	local db = ns.db
	if type(db.bounties) ~= "table" then db.bounties = {} end
	if type(db.bounties.mails) ~= "table" then db.bounties.mails = {} end
	return db.bounties.mails
end

-- The inbox: a tagged mail with gold from a member who owes the character
-- is a payment received. items: { { sender, subject, money, key } }.
function Mailbox.OnInbox(items)
	local seen = Seen()
	local noted = 0
	local _, owed = Bounty.Debts(Identity.me.tail)
	for _, item in ipairs(items) do
		local key = item.key or table.concat({ tostring(item.sender), tostring(item.subject), tostring(item.money) }, "|")
		if not seen[key] and type(item.subject) == "string" and item.subject:sub(1, #Mailbox.TAG) == Mailbox.TAG
			and type(item.money) == "number" and item.money > 0 then
			local canon = Identity.Canon(item.sender)
			for _, debt in ipairs(owed) do
				if Identity.Canon(NameOf(debt.from)) == canon and debt.received < debt.copper and Bounty.DebtStatus(debt) ~= "pending" then
					if Bounty.Received(debt, math.min(item.money, debt.copper - debt.received)) then
						seen[key] = Util.Now()
						noted = noted + 1
						ns.Print(L.BOUNTY_MAIL_RECEIVED:format(Money(item.money), item.sender))
					end
					break
				end
			end
		end
	end
	-- The oldest marks go past the cap.
	local count = 0
	for _ in pairs(seen) do count = count + 1 end
	if count > KEEP_MAILS then
		local oldest = {}
		for key, at in pairs(seen) do oldest[#oldest + 1] = { key = key, at = tonumber(at) or 0 } end
		table.sort(oldest, function(a, b) return a.at < b.at end)
		for index = 1, count - KEEP_MAILS do seen[oldest[index].key] = nil end
	end
	return noted
end

local function ReadInbox()
	if not Util.Fn(GetInboxNumItems) or not Util.Fn(GetInboxHeaderInfo) then return end
	local count = Util.Get(GetInboxNumItems)
	if type(count) ~= "number" then return end
	local items = {}
	for index = 1, math.min(count, 50) do
		local values = Util.Call(GetInboxHeaderInfo, index)
		local sender, subject, money, daysLeft = values[3], values[4], values[5], values[7]
		if type(sender) == "string" and sender ~= Util.SECRET and type(subject) == "string" and subject ~= Util.SECRET then
			items[#items + 1] = { sender = sender, subject = subject, money = tonumber(money),
				key = table.concat({ sender, subject, tostring(money), tostring(math.floor((tonumber(daysLeft) or 0) * 24)) }, "|") }
		end
	end
	Mailbox.OnInbox(items)
end

--------------------------------------------------------------------------------
-- The box beside the mail window
--------------------------------------------------------------------------------

local function Build()
	if box or type(MailFrame) ~= "table" then return box end
	box = CreateFrame("Frame", nil, MailFrame, "BackdropTemplate")
	box:SetSize(300, 60 + ROWS * 26)
	box:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 6, -30)
	Theme.Panel(box, 14, 4)
	Theme.Parchment(box, 0.14)
	box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	box.title:SetPoint("TOPLEFT", 12, -12)
	box.title:SetText(L.BOUNTY_TO_PAY)
	box.title:SetTextColor(Theme.Color("gold"))
	box.empty = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	box.empty:SetPoint("TOPLEFT", 12, -36)
	box.empty:SetText(L.BOUNTY_NOTHING_TO_PAY)
	box.empty:SetTextColor(Theme.Color("muted"))
	box.rows = {}
	for index = 1, ROWS do
		local line = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		line:SetPoint("TOPLEFT", 12, -36 - (index - 1) * 26)
		line:SetWidth(150)
		line:SetJustifyH("LEFT")
		line:SetWordWrap(false)
		local fill = Theme.DarkButton(box, L.BOUNTY_FILL_MAIL, 120, 20)
		fill:SetPoint("TOPRIGHT", -10, -32 - (index - 1) * 26)
		fill:SetScript("OnClick", function(self) Mailbox.Prepare(self.debt) end)
		box.rows[index] = { line = line, fill = fill }
	end
	return box
end

function Mailbox.Refresh()
	if not Build() then return end
	local list = Mailbox.ToPay()
	box.empty:SetShown(#list == 0)
	for index, row in ipairs(box.rows) do
		local debt = list[index]
		if debt then
			row.line:SetText(L.BOUNTY_MAIL_LINE:format(Money(debt.copper - debt.paid), debt.toName or NameOf(debt.to), debt.claim.bounty.name or "?"))
			row.fill.debt = debt
			row.line:Show()
			row.fill:Show()
		else
			row.line:Hide()
			row.fill:Hide()
		end
	end
	box:SetShown(#list > 0)
end

ns.On("MAIL_SHOW", function()
	Mailbox.Refresh()
	ReadInbox()
end)
ns.On("MAIL_CLOSED", function() if box then box:Hide() end end)
ns.On("MAIL_INBOX_UPDATE", ReadInbox)
ns.On("MAIL_SEND_SUCCESS", function()
	local sent = lastSend
	lastSend = nil
	if sent and Util.Now() - sent.at <= SENT_WINDOW then Mailbox.OnSent(sent.recipient, sent.subject, sent.money) end
	if box and box:IsShown() then Mailbox.Refresh() end
end)
ns.Hook("BountiesChanged", function() if box and box:IsShown() then Mailbox.Refresh() end end)

-- The bounties' two tests of the Tests panel (see UI/Alerts.lua): the demo
-- of the Bounties tab, and the payment through the real mailbox.
if ns.Alerts and ns.Alerts.SetTestAction then
	ns.Alerts.SetTestAction("demo", function()
		ns.Bounty.Demo(true)
		if ns.UI and ns.UI.SelectBounty then ns.UI.SelectBounty("demo.1") end
	end)
	ns.Alerts.SetTestAction("mail", function() Mailbox.TestDebt() end)
end

ns.Hook("Login", function()
	if Util.Fn(hooksecurefunc) and Util.Fn(SendMail) then
		hooksecurefunc("SendMail", function(recipient, subject)
			local money = Util.Get(GetSendMailMoney)
			lastSend = { recipient = recipient, subject = subject, money = tonumber(money) or 0, at = Util.Now() }
		end)
	end
end)
