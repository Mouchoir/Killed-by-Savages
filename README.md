# Killed by Savages

A guild kill board for World of Warcraft: Forever. It counts the enemies each
member kills, by player (all characters together), by character and for the
whole guild, in the open world and in battlegrounds, and shows leaderboards,
the latest kills and deaths, the enemies the guild kills the most and those
who kill it. Every member running the addon shares its journal with the
guild, so everyone sees the same board.

Since 1.0.7 a member can also put a price on an enemy player's head, which
the members who kill it share; the board plays the moments of a fight as
short animations (your kills, the podium of the week, the bounties); and it
comes in two looks, Savages and Classic.

Built for the guild Savages; it works for any guild, on either faction: the
enemy is the opposite faction of whoever runs it.

Discord (new versions, bug reports, ideas): https://discord.gg/wqYecPR8yC

## How it counts

On Forever the combat log is closed to addons and many values are secret.
The addon rests on what the client still gives, measured with a probe before
it was written (see `probe/`):

- **Kills** are the honorable kills the server grants (`PLAYER_PVP_KILLS_CHANGED`
  and the lifetime counter), so an assist counts like a killing blow, as in
  the game. A few seconds after each one the addon names the victim: a
  killing blow by you, your pet or your group (`PARTY_KILL`), or else the enemy
  player who died next to you at that moment (`UNIT_DIED`). Killing blows and
  assists are shown apart. Honorable kills that come within two seconds of
  each other are named together: as many enemy deaths as kills name them
  all, more deaths than kills name none.
- **Deaths** come from the death recap, which names the killer (player or pet)
  and the spell. The recap does not say who owns a pet: when the pet was a
  unit the client knew (a target, a nameplate), its owner is the player
  the client says controls it, or the name its tooltip gives ("Familier de
  ..."), and the feed then says "killed by X's pet". A name from the
  tooltip alone finds the enemy player of that name the client read lately
  (names are unique on Forever). Since 1.0.10 a death to a pet whose owner
  is known is the owner's: it counts on the owner's row of "Our killers",
  its score and its card ("3 of them by its pet"). When nothing told the
  owner, the recap may, by a strict rule: its one enemy player is taken for
  the owner when a hunter or a warlock, and only when the recap holds no
  other pet and no hit whose source the client hides; with a second player,
  or a lone player of another class, nothing is deduced. A pet whose owner
  stays unknown keeps its own row, by its name, as before (all unnamed cats
  are "Cat"). Each death also keeps
  how many seconds the character had been alive again since its last revive
  (back from the ghost or raised where it fell), up to an hour: the ground
  for telling a killer who waits by the body. Only PvP deaths count. A death
  whose blow came from a creature, the world (a fall, drowning) or the
  character itself (a curse that hurts its bearer) counts only when an enemy
  player or pet hit within the 10 seconds before: that enemy is then the
  killer. The recap keeps only the last hits, so an enemy's hit pushed out
  of it by others is not seen. Versions before 1.0.7 wrote deaths to the
  character's own blow as deaths to a player: every 1.0.7 client leaves
  them out, whoever's journal holds them. The client fires PLAYER_DEAD
  twice at times: within a few seconds it is one death.
- **An enemy's level** is one for the whole guild since 1.0.14: the highest
  any member's client ever read, in a kill, a death, a price on its head, or
  because a member met again, in the open world, an enemy the guild knows.
  That member's board shows it at once, the others' within a few minutes. It
  never goes down and it is the same on every list, card and bounty. One
  read in a battleground is left out.
- **The levels on a line of the Guild tab** are those of that moment, the
  member's and its enemy's, and stay so: since 1.0.14 each kill and each
  death carries its author's own level. A line from a version before, or an
  imported one, does not say it: the member's level shows there only when it
  was surely that one, since this client had already seen the member at it
  and the guild's roster still gives it after the line; else none shows. The
  enemy's shows when the member's client read it then, so never for a
  battleground, which hides it.
- **Battlegrounds**: enemies are secret inside, so each HK is recorded live
  with its time and subzone only. When the match ends the scoreboard becomes
  readable and is kept as a match record: your row, and the row of every
  guild teammate on the board, credited with or without the addon. The
  "enemies killed" of a battleground are the guild's killing blows on that
  board or, when higher, the HKs of the member who took part in the most
  deaths: a floor, since members' HKs overlap when they fight together. A
  match left with no scoreboard (left early, or by a logout or a
  disconnection inside it) is closed with what the journal itself holds:
  the kills and the deaths written, no killing blow. When a teammate's
  scoreboard of that match has your row, that row stands and the match
  counts once.
- **The guild total** counts each enemy death once, whoever took part.
- **Players** are the characters of one Battle.net account that are still in
  the guild, grouped by a salted hash of the BattleTag; the tag itself is
  never kept or sent. A character that leaves the guild drops out of its
  player's total; the guild keeps what it did.
- **One guild at a time**: the board shows the guild of the character you
  are playing. The saved data is the account's, so it can hold the journals
  of several guilds: a character of yours in another guild is not listed
  with your others here, its kills count for its own guild, and its journal
  is not handed to this one. A journal belongs to the guild its character
  was last seen in.
- Periods are weeks aligned on the server's weekly reset, plus all time.

Each character keeps an append-only journal of its records, chained by the
server's lifetime count, and broadcasts new ones to the guild. History moves
between members by whisper, page by page, deflated, from whoever holds it,
so a member who logs in later still ends up with everything, including the
journals of members who are offline. Records of a character are accepted
live only from that character; pages from a third party must pass validation
and the chain, and are dropped if the author's own count contradicts them.
Since 1.0.12 a client takes lines of its own journals from others only to
give back what the character being played lost: the records of a session a
crash kept from being saved, up to the count the server's counter shows at
the next login, or the journal of a character whose saved file no longer
held it. Nothing is taken back for the account's other characters, nor the
records of a lost session that brought no honorable kill: the next records
take their numbers.

## Commands

| Command | What it does |
|---|---|
| `/kbs` | Open or close the kill board |
| `/kbs status` | Where the addon stands on this character |
| `/kbs options` | Open the options |
| `/kbs discord` | The Discord link, in the chat and selected in the Bug / Suggestion panel of the board's title bar, ready to copy |
| `/kbs preview` | Example lines of the kill feed, to see how it reads on this client; nothing is recorded |
| `/kbs test <name>` | Play one moment of the alerts as a test (also `/kbs essai`); nothing is recorded or sent. `/kbs test list` gives the names |
| `/kbs import` | Take the probe's records into this character's journal (see below) |
| `/kbs debug` | Errors and sync state, for bug reports |

Options, in the board's Options tab (at the right end of the tab row, at
the foot of the rail in the Savages look; the game's Settings page for the
addon opens it too), on four pages: General (the look, the minimap button,
reminders of new versions, the window scale and the kill feed),
Animations, Bounties, and Tests, which plays each moment of the alerts
again (see below). The scale applies when the slider is let go. The kill
feed is on by default for every player since 1.0.13 (from 1.0.7 for the
members of the guild Savages only), once: a player who unticked it, or
whose feed went off as its tab was closed, keeps it off. Ticked, every kill and
death of the guild in the world is a line of the chat, the member of the
guild always first: "X
(38) killed Y (41) (2-1)", "X (38) was killed by Y (41) (2-2)". The score
is the member's kills on that enemy against the enemy's on the member, in
the world. A name is followed by its level: the member's as it was then
(from a version before 1.0.14 the guild roster's, its profile's when the
roster has none), the enemy's as the member's client read it at that kill or
death, in the colour the game itself rated
it with against the member (grey, green, yellow, orange or red, as on the
target frame), and as the target frame's skull when the game hid it as too
high. The addon rates nothing by itself: a level recorded by a version
before 1.0.3 has no rating and shows plain, and an enemy whose level the
client did not read gets none. A battleground hides whom a member kills,
so its kills and deaths give no line: the match gives one when it ends,
from its scoreboard, "X (38) finished a match in Arathi Basin: 12 kills, 3
killing blows, 4 deaths". The bounties have their lines too: a price put on
a head, a bounty filled.
The lines go to a chat tab named "Kills". While the character has no such
tab they are not shown. Since 1.0.13 the addon makes the tab ready once per
character, 25 seconds after login: it writes it in the character's chat
setup (named Kills, docked after the last tab, receiving no chat channel)
with the client's own setters, a line says so, and the tab appears at the
next `/reload` or login, built by the client as it builds every tab. Only
when the tab is missing beyond doubt (two looks 10 seconds apart, no
window of that name, even closed) and out of combat, of instances and of
the chat lockdown; otherwise at a later login. Unticked or sent to the
main chat in that same session, the setup is taken back. Short of that,
a line in the main chat says how to make the tab: 25 seconds after login,
each time the board opens, and at the first line that finds no tab. The
second box, "In the chat tab named Kills", unticked, sends the lines to
the main chat instead. The tab is also the player's to make (right-click
the General tab, "New Window", name it Kills), or the Options tab makes
it: while the feed wants a tab that is not there, a button, "Create the
Kills tab (reloads the interface)", opens it and reloads the interface in
the same breath (a tab made ready at this login: the reload alone shows
it). Closing the tab turns the feed off. That button aside, the addon
never opens, closes or selects a chat window: run from an addon, the
game's chat window code marks the chat edit box as the addon's, and for
the rest of the session a group message fails on a secret value and
`/invite` is refused as a protected call (seen with 1.0.0, fixed in
1.0.1). The reload that follows the button ends that session, and the
mark with it. Making the tab ready runs none of that code.

`/kbs preview` writes a dozen example lines where the feed's lines go (its
tab when there is one and it is wanted, else the main chat), made by the
code of the real lines from kills and deaths that never happened, with the
character played as the member: a way to see the colours, the skull and the
wording on one's own client. Each line is marked as an example; nothing is
recorded, nothing is sent to the guild, and no setting changes.

The link to the addon's Discord sits in the board's title bar since 1.0.7:
the Bug / Suggestion button, left of the close button and drawn like it,
opens a small panel with the link in a box. An addon cannot open a browser,
so the box keeps its text whatever is typed in it and selects it whole when
clicked, for the copy shortcut to take it. A second click on the button, a
click elsewhere or Escape closes the panel. `/kbs discord` says the link in
the chat and opens the panel with the link selected.

A player shows on the players ranking under its display name alone, its
characters in the tooltip. The name is set in the Me tab: any name, or the
name of one of its characters with the button next to it. The name is the
account's: a player shows under the one its characters stated last, so an
alt that has not logged in since a change does not bring the old one back.

A player can also say which of its characters is its main, with the button
next to it in the Me tab; the button again names none. The main goes out
with the profile of whichever of its characters is played, and is the one
its characters stated last. Since 1.0.13 a player that names none (or one
no longer in the guild) has a main by default: among its characters not at
the guild's rank of alts and not called an alt by their guild note (see
Guild ranks to give), one already at the rank expected of a main or above,
else any of them; of those, the first to start
recording, which is when its journal's first line is dated, the same in
every copy of it. Characters with nothing held yet come after, then the
order of their GUIDs decides, so every member's board picks the same one.
With no rule on ranks, the main by default is simply the first character to
record. The Me tab shows it on its button ("Main by default"; a grey star in
the Savages look), and the button of the main named again brings it back. A
player with no display name goes by its main, named or by default; one
whose characters all hold the rank of alts, or are called alts by their
notes, goes by the first of them to record. The Me tab lists every character of the player the board knows,
with or without a kill in the period.

A bar above the lists finds and narrows. Its search box takes any part of
a name, whatever the case or the accents ("sor" finds "Søren"): on the
Players tab a player by its name or the name of any of its characters, on
the Characters tab a character by its name or its player's, on the Hunt tab
an enemy on both boards. The Characters tab adds an icon per class on the
list, two level bounds (the levels are the guild roster's) and the three
roles; the Hunt tab the classes. Several classes or roles can be chosen at
once, "Clear" takes everything off, and the bar says how many rows are left
of how many ("6 of 22", "6/22" where the room is short, nothing where there
is none). A row a filter cannot judge (no level known, no role chosen)
is left out while that filter is set. There is no dropdown anywhere: the
client's own trips a menu assertion on Forever.

The week shown starts at the server's weekly reset, where its counts start
again, and the board says so rather than leave an empty list to be wondered
at. Next to the big number: since when the week runs ("since Wednesday
11/11 at 05:00"), or the dates of last week. On hover of a period's button:
its dates in full and, for the week, when it starts again. In place of an
empty list, in a guild that has a history: that the counts started again,
when, and that what came before is under "Last week" and "All time". Reset
times are shown to the nearest minute, in the player's local time.

The role (tank, healer, damage) is what each player says its character
plays, chosen with three buttons on the character's line in the Me tab;
the chosen one clicked again removes it. The role of the character played
goes out with its profile. The role of another character of the same game
account is said to the guild by the one played (it cannot speak while it
is offline), taken when both characters stated the same BattleTag hash in
their own profiles, and said again by the character itself at its next
login. A character of the player on another game account keeps its own
role: its buttons rest. The role is not read from the client:
Forever's talents are one free tree and nothing in it names a role, so the
addon does not guess one. `/kbs debug` prints what the client answers to
the spec and role calls, to see whether it could be read one day. A member
on a version before 1.0.1, or who chose nothing, has no role.

Guild ranks to give. The character that holds the guild's first rank (the
guild master's, whatever the guild calls it) has a button in the Options tab
that opens a small dialog: the rank a main must hold at least once it runs
the addon, the rank of alts (or none: alts are then not looked at), and the
rank from which members see who falls short. The rule goes out in a guild
message taken only from the roster's first rank, and only when newer than
the one held; that character says it again at its login and to members who
log in while it is online, so a member gets it the first time both are
online. It is kept with the names of its ranks: when one is renamed or
moved, the rule rests until it is sent again, rather than point at another
rank. For the members allowed to see, a chevron before the rank marks a
character (Characters tab) or a player (Players tab) with a rank to give,
up for a rank more and down for a rank less, and the tooltip says which
rank it holds and which is expected. One with nothing to show for the
period is listed for them all the same, after the ranking, with zeros: a
member who just installed the addon is seen before its first kill, and the
search finds it. On the Players tab the "Ranks to give" button, which says
how many there are while there are any, opens a list of its own (since
1.0.13; until then it kept the marked players of the ranking): one line per
character whose rank is not the one expected, with the rank it holds, the
one expected and why (its main, its main by default, an alt, its guild
note, no main), the first ranks to give first, then by the rank held and
by name; the same whatever the period, the zone and the kills, so the
period and the zone are greyed while it is open. The search narrows it,
and a line clicked opens its player's card in the Savages look. The right
to see is read from the rank held each time it is asked: a demotion takes
the marks, the rows added, the button and its list away, a promotion
brings them back.
The main, named or by default (since 1.0.13: until then nothing was
guessed), is held to the expected rank or above and the player's other
characters to the rank of alts, no other: a player with one character at
the rank of mains sees its other characters marked until they hold the rank
of alts, whichever of them it plays most. The tooltip says when the main is
one by default, and for an alt which main it is held against. A player
that names no main and whose characters all hold the rank of alts has no
main: as before 1.0.13, it is marked when none of them holds the expected
rank.
Since 1.0.13 a guild member's public note that starts with "reroll" (in
any case, spaces before it allowed) calls its character an alt: with the
addon it is never a main by default, though a main its player names stays
its main; without the addon the member is held to the rank of alts all the
same, the line saying its note. "Reroll" further on in a note counts for
nothing, and a note changed in the guild is read at once. Otherwise only
characters whose profile is held, which is what running the addon leaves,
are looked at: a member without the addon and without such a note has
nothing said of it. None of this is secret: every member reads every rank
and every public note in the game's own guild panel.

The window's footer says where the sync with the guild stands: the seconds
before the login announcement, the pages coming in, or how many journals are
held and how many members with the addon are online (the guild roster's
online members whose addon we know of). `/kbs status` prints the same line.
A member who held nothing of the guild is told once in chat when the first
journals arrive.

A member who runs an older version than a guildmate is told once per
session in the chat: "A new version (0.1.16) is available. Please update!",
with where to find help (`/kbs discord`). From 1.0.3 the board says it too:
the first time it opens in the session, or at once when it is open, a
small dialog names the version that is out and the one that runs, with how
to update. "Later" closes it until the next session. "Skip this version"
stops the reminders of that release, the chat line included, until the next
one. "Never remind me" stops them for good, and the Options tab's box "Tell
me when a new version is out" turns them back on, the release set aside
included. The Options tab's version line names the newer release whatever
was answered, as does `/kbs status`; the minimap button's tooltip only
while the reminders hold.
Hellos and profiles carry the version; a member who logs in with an older
one gets the newer one back from a member who runs it, and the profiles it
holds tell it at login when nobody newer is online. The login after an
update says hello however recent the last one, and from 1.0.0 every client
also tells the guild its version every 10 minutes (a presence message),
for members who logged in after its hello. The footer's right end reads
"6 players have an outdated addon" when some guild members run an older
version than the newest release around, our own player never among them:
hover the dotted number for
their names, versions and when each was last heard from. A player counts
once, judged by the character heard from last, so it drops off as soon as
any of its characters runs the new version. Since 1.0.12 it shows under
the main it chose, read as for the players ranking, when that main is one
of its characters in the guild; else under its display name, else (since
1.0.13) under its main by default, as on the players ranking. Builds
deployed by `scripts\dev.ps1` say `X.Y.Z-dev` and are never announced.

## Bounties

Since 1.0.7 any member can put a price on an enemy player's head: from the
**Bounties** tab ("Put a price"), from the Hunt tab, or from the offer made
after being camped (below). The form takes the target (the player's target,
or a name typed: the enemies of the guild's journals show), the bounty, from
0 to 1000 gold (0 is "for honor"), how long it lasts (1 day, 3 days, 7 days,
1 month, or for life), how it pays (once, or each kill up to 3, 5 or 10
kills) and a note of 80 bytes at most. One bounty per target at a time: a
member who puts a price on a target already priced gives that gold to its
pot instead. Any member adds to a pot, changes its share or takes it back
while the bounty is open. The poster can put its price again: the new
amount, note and duration (counted from then) replace the old, and how it
pays too while no kill has filled it.

- **Filling it.** A death of the target in the open world, after the price
  was put and before it ends, that a member's journal holds (a killing blow,
  its pet's, or an assist) fills the bounty: battlegrounds hide whom a
  member kills. Kills of the target within five seconds of each other are
  one death. The members whose journals hold that death share the bounty:
  the one with the killing blow is the hunter, the others contributors. A
  bounty paid once closes at its first kill; one paid each kill is filled
  again by each death at least ten minutes after the last, up to its number
  of kills. A bounty also ends when its time runs out, or when its poster or
  a herald (a member of the guild's two first ranks, whatever the guild
  calls them) withdraws it, which they can do while no kill of it is due.
- **Proof.** A kill is witnessed when two members' journals hold the death,
  or when a member whose journal holds no kill of it saw the target die
  close by: its client then writes a witness line. It stands alone
  otherwise. The poster or a herald validates or contests a kill, a
  herald's word over the poster's and the latest herald's over another's.
  A kill alone puts a small card in the bottom right corner for them
  (since 1.0.12; a window above the middle of the screen before), never
  during a fight: it hides as one starts and comes back after it. It says
  in a few words what should make one doubt the kill, in full on hover:
  nobody else saw the death, its hunter never had a witness, the target
  was green or grey for the hunter. Gold is due from
  a witnessed or validated kill. Since 1.0.12 a bounty fills at its first
  proven kill: a witnessed one when it is made, a validated one when it is
  validated. A kill alone fills nothing yet: the bounty stays open and the
  kill waits for a word, and a kill proven before it takes the bounty (the
  kill alone is "Overtaken": it counts for nothing, nobody is asked about
  it any more). Before 1.0.12 a kill alone filled the bounty and its gold
  waited. The bounty's detail names the witness of a witnessed kill. The
  poster or a herald can also contest one member's share of a kill with
  its "Shares" button (since 1.0.12): the others keep theirs and share the
  pot, and a herald's word on a share stands over the poster's. The last
  share left is the kill itself, contested whole; a contested share that
  leaves a single player makes it a kill alone, which waits again. A
  contested kill fills nothing: the bounty is open again. Since
  1.0.11 nobody validates or contests a kill that pays them (the card,
  the buttons and the addon itself ignore their word). The poster's own
  kill on a bounty that only the poster put gold in (or none) does
  nothing: the bounty stays open. A kill on which nobody owes anything (a
  bounty for honour) is "For honour": nothing is at stake, nobody is asked
  about it and no decision changes it. Only what comes after the price was
  put counts for it: a death, a witness line, and a decision, which counts
  for the bounty it names alone, once the kill was made. A share given
  after a kill counts for the kills after it.
- **Paying.** The addon moves no gold: the players do, by mail or by trade.
  Each giver owes each member who filled the bounty an equal part of its
  share of the pot, what the division leaves going to the hunter; nobody
  pays itself, nor another character of its own player. At a mailbox, a box
  beside the mail window lists what the character owes, and "Fill in the
  mail" puts the name, a subject tagged `[KBS]` and the gold into the game's
  send form: the player clicks Send, and the payment is written once the
  game says the mail went. A payment made by trade is noted with "Already
  paid (trade)". The receiver's client reads its inbox's headers at the
  mailbox (sender, subject, gold attached, never the text) and notes a
  tagged mail with gold from a member who owes it, once. A debt is unpaid
  after two days; a payer late by more than three days has its new bounties
  and shares refused by every client until it pays.
- **The tab.** It lists the open bounties, those filled in the last seven
  days, or all of them. The one chosen shows who put it, how it pays, its
  pot and its givers, its kills with their proof, what the account owes or
  is owed for it, and the buttons that apply: add to the pot, withdraw,
  validate or contest, follow. Its "Last seen" column gives where and how
  long ago the target was last met: seen by you or by a member, killing a
  member (or its pet doing so), killed by one, seen dying, even before its
  bounty was put; the mouse on it gives the date and the time (Savages
  look). It stays over a /reload. The tab's count is what waits for the
  account: debts to pay, kills to validate. The Hunt tab's Bounty column
  gives an enemy's pot; a click on its row shows the bounty, or opens the
  form to put one. An enemy's tooltip in the world gives its bounty, its
  pot and who put it. The kill feed has a line for a price put and one for
  a bounty filled. News counts from the account's first look: a member who
  just installed the addon is not told of the guild's past bounties.
- **Spotting a target.** There is no radar: an addon sees what the game
  shows the player. The client reads the enemy nameplates (about 40 yards,
  when they always show), the target and the mouseover. An open bounty's
  target in sight gives a band, "Bounty in sight", with a Target button
  (at most once every five minutes per target), a claw over its nameplate,
  and a short "seen" message to the guild, at most once every two minutes
  per target for the whole guild. In a fight the claw alone shows: the
  band comes with the first look after the fight. A dead target gives
  nothing. A target seen by a member, killing a member or killed by one is
  a signal: the members who follow that bounty are told wherever they are
  ("Bounty spotted", with a Waypoint button that pins the place on the map
  and a Join button), the others when the signal comes from their zone and
  is less than ten minutes old. Nobody is told of their
  own kill of the target or death to it, nor of a target they have in
  sight. A member follows the bounties it posted or gives to, and any bounty
  it chose to follow on the tab. Join whispers the member who saw the
  target a request: an addon cannot invite, so that member gets a window
  with an Invite button, its own click, and being grouped moves the player
  to the member's layer. Nothing of this in a dungeon or a battleground,
  where enemies are secret, unless the "spotted" alerts of the bounties
  followed are asked there too.
- **The nameplates question.** Spotting works best with enemy nameplates
  always shown. In the guild Savages, at the first open bounty and out of
  combat, the addon asks once whether to turn them on. "Turn on", or "Show
  the plates" on the Bounties page of the Options in any guild, sets the
  game's settings listed under "What the board takes on trust". Nothing
  changes without that click.
- **Being camped.** Killed three times in an hour by the same enemy (a pet
  counting for its master), each time within 90 seconds of coming back to
  life, a player is offered to put a price on that enemy, with the form
  filled ("Killed me 3 times in 12 minutes in Hillsbrad Foothills."):
  "Later", "Not this enemy" (for 24 hours) or "Never offer"; at most once a
  day per enemy.

A client before 1.0.7 keeps the bounty lines like any record of a kind it
does not know, and shows no bounty.

## Alerts and animations

Since 1.0.7 the board plays the moments of a fight as short animations,
with a game sound each:

- **Your moments**: a kill, killing blow or assist, with the score between
  you and that enemy; a kill spree (3 kills without dying is a Feast, 5
  Carnage, 7 Massacre, 10 Slaughter, 15 Savage, then every 5 more); your
  nemesis slain (the enemy who killed you the most, 3 times at least); your
  favourite prey (the enemy you killed the most, 5 times at least), both
  counted on the character played, in the open world, this week by
  default as the board's card shows them; since 1.0.10 the Animations page
  chooses this week, all time (as before), or both, and the minima (3, 5,
  7 or 10 deaths for the nemesis, as many kills for the prey; 3 and 5 by
  default, as before), and a banner of the week says so ("This week, he
  led 3 - 4", "Your favourite prey this week, for the 7th time"); your
  player entering or leaving the week's podium (the first three of the
  Players tab), at most once every ten minutes, never at the weekly reset
  nor for what comes in during the minute after login.
- **The bounties**: a head taken (a bounty filled by you), your target
  fallen (a bounty you put or gave to, filled by other members), a bounty in
  sight, spotted by a member, in your zone, the windows of the section
  above (camped, a join request, the nameplates question) and the card of
  a kill to validate.
- **The guild**: a small card at the side for another member's kill, off by
  default.

They show in four places: the centre banner, one at a time by priority
(head taken, nemesis, spree, podium, target fallen, prey, kill), at most
three waiting, the least important dropped (the kill feed keeps
everything), kills within two seconds making one banner, and in a group of
six or more only killing blows having one; the top band (in sight, spotted,
in your zone), one at a time, the more urgent first, never during a fight
nor with a banner (it waits for them, a banner on its way included, and a
banner sends it away), fading in and out where it stands, nothing on it
moving or growing; the windows, which wait for the end of a fight; and
the claim card, small, in the bottom right corner, one at a time, hidden
as soon as a fight starts and back after it. Nothing plays in a dungeon
or a battleground, where enemies are secret, but the band of a followed
bounty spotted when the option asks for it. Banners also play during a
fight, unless asked not to. The Target and Invite buttons are the game's
protected buttons: they are set up out of combat, and a fight can neither
hide nor move them, so their alert stays until it ends.

With "Stamp and screenshot at each bounty kill" ticked, at each bounty
kill of yours a stamp crosses the screen and the game takes a screenshot,
in its Screenshots folder, after the fight when there is one; for a kill
alone, a line in the chat says to post it on the Discord for a herald to
validate.

The Animations page of the Options turns each kind on or off, turns them
all off, and has "Move and resize the alerts": the centre banner, the top
band, the windows and the claim card are dragged where the player wants
them and sized from 50 to 200 % (the corner, or the mouse wheel), out of
combat; "Default" puts them back. The Tests page, or `/kbs test <name>`,
plays any moment with invented names and numbers, marked "Test", even when its
animation is off; nothing is written to a journal or sent to the guild.
Three tests use the real game, marked with a gold dot: "My target has a
price" (your real target, treated as a bounty target for a minute), "Claim
to validate" (a real screenshot first) and "Bounties to pay" (the real
mailbox: one silver owed to a character you target; sending it is yours,
and it is noted as a test). "Demo bounties" fills the Bounties tab with
invented ones (open, filled, alone, unpaid, each kill) whose buttons act on
them alone; the demo ends when asked, when the board closes, or at the next
`/reload`.

## The look: Savages or Classic

The board comes in two looks, chosen on the General page of the Options.
**Savages**: a plain dark board, a rail on the left with the guild's logo
and one icon per tab, the period's count leading the header, one leading
column per list (the one sorted on, larger and lighter), faces in a thin
ring, and a card docked on the right for the player, the character, the
enemy or the bounty chosen (on the Players and Characters tabs, your own
row, your player or the character you play, keeps a fainter red while
another is chosen); an enemy's card gives its guild under its name
(`<Guild>`, the last one a member saw it in) and its race. **Classic**: the
board of 1.0.6. In both looks a name in Cyrillic (or Korean, or Chinese)
is drawn with the game's own file for those letters, never as squares.
The look is read when the board is built: one chosen
afterwards takes a reload of the interface, which the page offers with a
button.

What is new since 1.0.7 is on by default for the members of the guild
Savages only (the guild of the character played, by its exact name): other
guilds keep what they had and turn it on in the Options. A setting the
player never touched follows the guild of the character played; one the
player touched stays the player's, for the whole account. The kill feed
is on for every guild since 1.0.13.

| Setting | Guild Savages | Other guilds |
|---|---|---|
| Look | Savages | Classic |
| Kill feed (General page) | on, once: a choice made stays | on since 1.0.13, once: a choice made stays |
| Animate my moments (kills, sprees, nemesis, prey) | on | off |
| Entering and leaving the podium | on | off |
| Kill sprees | off | off |
| Animate the other members' kills | off | off |
| Banners during a fight too | on | on |
| Nemesis and favourite prey (1.0.10) | this week | this week |
| Nemesis from (deaths, 1.0.10) | 3 | 3 |
| Favourite prey from (kills, 1.0.10) | 5 | 5 |
| Sounds | on | on |
| Look for bounty targets around me | on | off |
| Warn me when one of them is in my zone | on | off |
| Stamp and screenshot at each bounty kill | on | off |
| Offer a bounty after being camped | on | off |
| Follow the bounties I post or give to | on | on |
| Follow alerts in dungeons and battlegrounds too | off | off |

A spree plays only with both "Animate my moments" and "Kill sprees"
ticked, and the podium only with both its box and "Animate my moments".
The nameplates question has no box: it is asked in the guild Savages only.

## Announcements

The **News** tab holds the guild's announcements: a raid night, an event,
anything with a date. An addon reads nothing outside the game, so an
announcement made on Discord gets here when a member allowed to publish
writes it in the board: a title, the day and the time of the event, a few
lines (600 bytes at most), the link of the Discord message, and whom it is
for. The link shows in a box to copy it from; an addon cannot open it.

- **Whom it is for** is said with what the addon knows of a character: its
  guild rank, its class, the role its player chose in the Me tab, a level
  from which it applies. Nothing chosen is the whole guild. A member it is
  not for neither sees it nor hears of it; a member who chose no role is
  told of an announcement for a role, rather than miss it.
- **Being told**: while the event is still to come and the announcement
  has not been looked at, one line in the chat, a count on the tab, and a
  minimap button that goes red and dark in turn. The board opens on the
  tab. Looking at the announcement once ends all of it, and so does the
  event passing, looked at or not. A correction is to look at again. The
  box under the list turns the telling off for good; the announcements
  stay on the tab.
- **Who may publish** is a rule of the guild's first rank, set on the tab:
  every rank from the first down to the one it names. Until it says
  otherwise, the two first ranks. Those ranks also correct and remove any
  announcement, and see them all, whoever they are for.
- **How it gets around**: said once on the guild channel when published,
  then handed by whoever holds it to a member who logs in later, the way
  the journals are. An event is kept two weeks after its date.

## The guild's event log (officers)

The game writes who invited whom, who joined, left, was promoted, demoted
or removed in the guild's event log, and the server keeps only its last
hundred lines, a few days of a busy guild. An officer's client (a rank
allowed to speak in officer chat) reads that log at login and after roster
changes, at most every two minutes, and keeps every line. The officers'
clients then hand each other the lines they lack, so a line one officer
read reaches the others, the guild master's among them, even when they are
never online together: another officer carries it. Only officers read, ask
and answer, and a client takes lines only from a member the roster says is
an officer at that moment; other members' clients ignore all of it.

Nothing shows in the board: the merged log is in the SavedVariables,
`KilledBySavagesDB.guildLog["<guild>"].lines`, oldest first, each line one
string, `type;player;by;other;rank;at;seen;flags;ids` (the type as one
letter; flags `a` for a rough date and `x` for a gap; ids the officers'
accounts and line numbers). Up to 1.0.10 the lines were tables, in
`events`: those are taken in at login. The client dates a line by its age
in whole hours, so `at` is good to the hour: the event took place in the
hour before it, and `seen` is when an officer first read it. A line read by
several officers is kept once, with the earliest of their dates; two real
lines alike stay two. A gap marks a line before which events may be
missing: more happened between two reads than the server keeps, and no
officer read in between.

A guild keeps 20000 lines at most, several months at the pace of a busy
guild. Past that, copies go first: a line whose event another line holds
already (the same type and rank, the same names where both have one, dates
as close as one line read twice). The line kept is the one with the most
names, then the earliest date. In doubt both lines stay: two lines of one
read, or two real lines alike on either side of a hole. Only once no copy
is left do the oldest lines go, down to a little under the limit. The work
is spread over frames, a few lines each, so the game never stops for it.

The client gives a name empty until it has looked it up. A read that differs
from the lines kept only by such a name, at their own place, is the same
read: nothing is added, and the line kept takes the name from the next read
that has it. Up to 1.0.10 such a read looked new and went in again, whole,
on every officer's client; at login the client puts those copies back
together, each line once with every name it was read with. `merged` lists,
by officer's account, the line numbers dropped as copies, so the reads
still join up across them. A read that starts an officer's journal (its
first, or one after a hole) has no line before it to say where its first
line goes: while that line comes unnamed, the log is read again 5 seconds
later, three times at most, then the read goes in as it is. `asOf` is when
the log last changed, `readAt` when this client last read the server's log.

## Import from the probe

A character that ran the probe (below) before installing the addon does not
start from zero: at its first login, if its journal is still empty, the
addon reads the probe's SavedVariables and turns what they hold for that
character into its first records, chained by the server's counter like live
ones: kills with their victim and place, deaths with their killer, each
battleground's final scoreboard, and counter records for the HKs the probe
did not see. The probe's file is account-wide; its session list says which
character was playing when. A file left by a probe older than 0.1.3, which
did not match HKs with the blows and deaths around them, is matched by the
import itself with the same rule. Nothing is written unless every record
validates and the chain ends at the counter the server shows now; `/kbs
import` says why otherwise. The import happens once.

A journal that already has records, because the probe folder was gone when
the addon first ran, takes the probe's data from before the addon's first
count as backfill: kills appended after the head as `B1` records, each at
its own time with its victim, matches as `C1` records with their
scoreboard, both outside the counter chain (that first count already held
them), deaths as they are. The "before the addon" count shown in the
tooltips and `/kbs status` shrinks by the kills placed in the world and the
HKs of the matches placed. Put the probe folder back, keep its
SavedVariables, log in: the backfill runs on its own.

## What leaves your client

Only hidden addon messages to your own guild (the guild channel and whispers
to guild members), never chat text, and never anything outside the game:
your kill and death records (time, the victim's or killer's name, class,
race and level, how the game rated that level against your character, the
map position, your lifetime honorable kill count and, since 1.0.14, your own
level then), since 1.0.14 also the level of an enemy your guild knows when
your client reads a higher one (the enemy's GUID and that level, at most one
line every five minutes), the
scoreboard rows of your battlegrounds, and your profile (character name,
class, race, realm, level, the salted BattleTag hash, your display name, the
role you chose for the character, which of your characters is your main,
the addon version), the role you set for another character of your account,
the rule on ranks if you hold your guild's first rank, the announcements
you write and those of your guild you hold (title, date, text, link, whom
they are for), with the rule on who may publish, the version and the
BattleTag hash again in the presence
message every 10 minutes, and, if your character is an officer, the lines
of the guild's event log your client read or was handed (type, names, rank,
hour), to the guild's other officers, with your account's random id. There
is no server; the guild's members hold the data.

The bounties add their lines to your journal, shared like the rest: the
prices you put (the target's name, class, race, level, sex and GUID, the
game's id of a character; the amount, the duration, how it pays, your
note), your shares of a pot and those you take back, your withdrawals,
your decisions on a kill (validated or contested), the witness lines your
client writes when it sees a target ever priced die close by and your
journal holds no kill of it (the target's GUID, your map and position),
the payments you make (to whom, how much, by mail or by trade) and those
your client saw come in (from whom, how much). Two short messages go with
them: "seen", on the guild channel, when your client sees an open bounty's
target in the open world (the target's GUID, your map and your position on
it), at most once every two minutes per target for the whole guild and
only while "Look for bounty targets around me" is ticked; and the join
request, whispered to the member who saw a target when you click Join (the
target's GUID).
The mails are the game's own, sent by your click, and the screenshots stay
on your disk.

## What the board takes on trust

There is no server to check anything: a journal is its author's word. What
each client checks of the others' is that a record is well formed and
within bounds (a record number below a million, counts and levels in their
range, no time in the future), that the lifetime count runs on from one
record to the next, that a live record comes from its author, and that
names, places and spells carry no escape code or control character, which
are taken out as the text comes in. What it cannot check is that a kill
happened: a member who edits its own saved file, or runs a modified client,
can write itself a journal that holds together, or scoreboard lines that
credit teammates. The board is a guild's own tally among people who play
together, not a ranking to compete on across guilds.

The announcements are held the same way. A copy handed on by a third
member cannot be told from its author's own, so what is checked is that
its fields are within bounds, that its text carries no escape code, that
its link is a web address, and that the member named as its writer holds
a rank that may publish in the roster at the time it is shown. A modified
client can write one in an officer's name, or a rule on who may publish.

The guild's event log is taken from officers only: a client takes lines
from a member the roster says is an officer at that moment, only lines it
asked that member for, and checks that they are well formed. A modified
officer's client could still hand over lines that never happened.

The bounties are journal lines like the kills, and every client works out
the same state from the same journals: who filled a bounty, who is the
hunter, who owes what. A withdrawal or a decision on a kill counts only
from the bounty's poster or from a member who holds one of the guild's two
first ranks in the roster when the client works the state out; a "seen"
message or a join request is taken only from a member of the guild. What
a client cannot check is that a kill, a witness line, a sighting or a
payment happened: a modified
client could write any of them. That is why a kill held by one journal
alone waits for the poster or a herald, while two journals, or one and a
witness, make it due. A modified client could also relay lines it made up
in another member's journal: since 1.0.12 a line that counts for the
bounties (a kill, a bounty, a decision, a share, a witness, a payment)
that came from anyone but its author counts once its author's copy, or
two holders of different players that each hold it sure themselves, say
the same, and the client asks again for such pages, the author first.
Before each page a holder says which of its lines it does not vouch for:
those it holds on another holder's word, or above the head their author
announced; a page from a client before 1.0.12, which says nothing before
it, vouches for none. Until then the bounty shows "N
lines to confirm", or does not show at all if it is its own line that
waits. The author's own client takes lines of its journal from others only
to give back what a crash or a lost saved file took (see above). Two characters of one player are one word: their player key comes
from the profile their journal brings, else from the key each last said
in a hello or a presence message, which the client keeps from one session
to the next, and a member that tells others what it holds says its key
first. This narrows forgery without ending it: a modified client can lie
about its own player key or about what it holds sure, and a member never
heard from counts as another player.
"Paid" is the payer's word (its client saw the game
send the mail, or its player clicked "Already paid (trade)"), "received"
is the receiver's client reading a tagged mail with gold in its inbox. The
addon itself moves no gold and reads no mail's text.

The addon changes the game's own settings in one case only, on the
player's click ("Turn on" in the nameplates question, or "Show the plates"
in the Options), out of combat: `nameplateShowEnemies` and
`nameplateShowAll` to 1, so that enemy nameplates always show, and
`nameplateMaxDistance` to the farthest the game accepts of 100, 60 and 41
yards. They are the game's settings: they stay as set if the addon is
removed, and the game's options or `/console` set them back.

## Install

From CurseForge (Killed by Savages, for World of Warcraft: Forever) or the
zip of the latest GitHub release: unzip `KilledBySavages-<version>.zip` into
`World of Warcraft\_forever_\Interface\AddOns` and restart the game.
Interface 16001 (Forever). Embedded libraries: LibStub, CallbackHandler-1.0,
LibDataBroker-1.1, LibDBIcon-1.0, LibDeflate. Members should run the same
version: a client keeps records of a kind it does not know, but only shows
the kinds it knows.

## Development

- Lint: `luacheck .`
- Tests: `luajit tests/addon_harness.lua` and `luajit tests/harness.lua`
  (the probe). Fake Forever clients in `tests/forever_mock.lua` load the real
  files, a fake guild channel links them (GUILD, WHISPER, lockdown, throttle),
  secret values are an object that fails on any read, and every SavedVariables
  write goes through a serializer that refuses what the game could not save.
  A client given `client.probe = { ... }` logs in with that table as the
  probe's SavedVariables.
- Deploy to the game: `scripts\dev.ps1 -Addon KilledBySavages` (or `dev.cmd`).
  Targets come from `-WowAddOnsPath`, the `KBS_WOW_ADDONS_PATH` variable, or
  a gitignored `scripts\dev.local.ps1` setting `$WowAddOnsPaths`. The deployed
  TOC says `X.Y.Z-dev`, so the guild is never told of a version that is not
  out; once the release tag is pushed, `-Release` deploys the build as
  published. A `/reload` in game loads it.
- Demo GIFs for announcements: `demo\KBSDemo` plays a scripted tour of the
  board in game, `demo\record.py` records it and `demo\makegif.py` makes
  one GIF per scene. See `demo\README.md`. The tour also runs in the test
  harness, so it fails there when the board's widgets change under it.
- Icon: `scripts\make-icon.ps1` draws `Media\Logo.tga`, the icon of the
  minimap button and of the addon list, from `art\savages-logo.svg`, the
  guild's logo: a disc with the claws, 64 px, a 32-bit TGA with alpha.
- Package: `scripts\package-addon.ps1` writes `dist\KilledBySavages-<version>.zip`.
  Pushing a tag `vX.Y.Z` runs `.github/workflows/publish.yml`: it builds the
  zip from the tag, creates the GitHub release with the zip (Wago Addons
  imports it from there) and uploads it to CurseForge. A `0.x` version or a
  `-beta` suffix is a beta, `-alpha` an alpha. `CURSEFORGE_API_TOKEN` is a
  repository secret.

## The probe (KBSProbe)

`probe/KBSProbe` is the throwaway dev addon that measured what the client
gives before the addon was written. It records, per context (world,
battleground): every `PARTY_KILL` and who landed it, the honor lines, the
server HK counters, the battleground scoreboard during and after the match,
the death recap, the map position, name formats, whether hidden addon
messages go through, and each HK matched with what was seen around it. It
is silent unless `/kbsp` asks, shares compact reports with the other probes
of the guild, and relays them for offline ones.

- Package: `scripts\package-probe.ps1` -> `dist\KBSProbe-<version>.zip`.
- Read results: `luajit tools/probe_report.lua <path to KBSProbe.lua>` prints
  a Markdown table, one column per probe.
