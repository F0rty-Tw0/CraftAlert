# Changelog

Player-friendly release notes for Craft Alert.

## [Unreleased]

- Requests without "LF" or "WTB" now alert too: "can someone make me a robe", "can you please enchant my bracers", "How much is 10+ STR Gloves cost?", "hey someone make me a robe", "does anybody make bags", "buying runecloth bag" and "LFG enchanter".
- Fixed: on WoW: Forever and Classic, "WTB Lionheart Helm" or "WTB black dragonscale helm" no longer alerts your tailor because of the word "helm". Items your crafters can make still alert. "Need mats for lionheart helm" no longer alerts either.
- "LF fiery", "LF fiery hammer" and "LF fiery x2 swords" now alert like "LF fiery weapon" when you know Fiery Weapon. "LF fiery belt" is still about a belt.
- Misspelled words seen in chat are now read correctly, such as "cloack", "shiled", "iint" and "greaater": "LF +5agi cloack" alerts with Cloak - Agility.
- Fixed: on WoW: Forever, one character could be saved twice, once with a realm and once without. A recipe you muted could still alert through the older copy, the greeting then called your own character "my alt", and the export under Linked accounts left out the character you play. The copies are merged at your next login: recipes, mutes and your main crafter are kept, and the character listens when either copy did.
- Fixed: a recipe you muted, or one Craft Alert leaves out, no longer alerts as another item with a similar name: "WTB Runecloth Bag" offered an Enchanted Runecloth Bag.
- Fixed: times such as "raid in 1h", "back in 2h" or "on for 2h" no longer count as weapon requests. "LF someone for 2h agility" and "for 2h wep agi" still do.
- "LF mighty sp 2h" and "LF mighty spellpower 2h" now alert like "mighty spell power 2h" when you know that enchant.
- Fixed: on WoW: Forever, an enchant asked for by its amount and slot, such as "LF 16sp bracer", "LF 70 armor cloak" or "LF 65sp 2h", now alerts your enchanter with that enchant. It used to alert your tailor, or nobody. "16+ sp" and "9agil" are read too, "65 spellpower 2h" names the right enchant, and "lvl 40 healing gloves" is no enchant.
- WoW: Forever: when nobody can make the exact enchant of such a request, the rest of the line counts: "LF 30sp weapon and bag" now alerts your tailor. "LF mp5 bracer and bag" still alerts your enchanter when you know that enchant, and "LF 20 sp gloves and resist cloak" does too, since both wants are enchants. A list of slots such as "LF 30sp weapon + gloves + cloak" also goes to your enchanter, unless the customer wants the pieces made, as in "need someone to craft gloves", "make me some gloves" or "gloves and cloak crafted". "LF bracers and gloves 20sp" goes to your enchanter too.
- WoW: Forever: with "Profession-word alerts" off, a request for an enchant you do not know, such as "LF 20 sp gloves", no longer alerts your enchanter. It still does while Craft Alert cannot tell what your enchants give, for example after a game patch until you open the Enchanting window, and in game clients that are not in English.
- WoW: Forever: only the exact enchant alerts. "WTB +7 agi bracer" no longer alerts when you only know the +9, and "greater agility bracer" no longer alerts for Superior. "7+ agi" and "agility bracer" still do.
- Fixed: on WoW: Forever, a request for two enchants you do not know, such as "LF crusader +10 stam on chest", no longer alerts. "Superior def to bracer" beside another want still alerts when you know Superior Deflection.
- Fixed: a crafter's ad that says "looking for work" no longer alerts, just like "LFW". A customer's "any enchanters looking for work? need +9 agi on bracers", "need enchanter looking for work" or "pst if looking for work" still does.
- Fixed: "anything you need" in a crafter's ad no longer counts as a request.
- Fewer false alerts from enchants named by one everyday word, such as Fishing, Skinning or Striking: "anyone fishing in STV?" and "LF striking +9" no longer alert.
- Fixed: a request that names a profession no longer alerts as another profession's item: "lf enchanter tb cloak 70 armor" offered a Green Silk Armor.
- Fixed: "LF bags for my bs alt" no longer alerts blacksmiths. The customer's own character is not the crafter they want.
- Fixed: asking for a rank you do not know no longer offers another one: "Superior Deflect bracer" offered Minor Deflect.
- Fixed: "any sleeping bag service?" no longer alerts tailors.
- Fixed: "WTB silk cloth" no longer alerts tailors. The customer wants the material, not cloth armor.
- "LF fiery weap", "fiery wep" and "fiery wpn" now alert like "fiery weapon" does, and so do "weapons", "weps" and "weaps".
- "LF enchantment on bracer" now alerts your enchanter. "Bag of enchantment" still goes to your tailor, and so do "enchanting bag" and "bag for enchanting stuff" now.
- Fixed: a count or price written against the word, such as "Fiery Weaponx3" or "bracers5g", no longer hides the request or makes the alert name another recipe. A recipe you muted stays silent with a count too.
- Fixed: everyday words such as "spend", "status" or "starts" are no longer read as a misspelled item or stat, except beside "chest": "LF enchanter +4 starts on chest" still asks for stats.
- WoW: Forever: the British spellings "defence" and "armour" are now read like "defense" and "armor".
- Fixed: the word "armor" alone no longer alerts as one of your armor recipes.
- WoW: Forever: "crusader & 30 sp weapon" and "crusader / 9 str bracer" are now read as two enchants, like "crusader and 9 str bracer".
- Fixed: "WTB arcanite helm" no longer offers an Arcanite Rod. A material or enchant name in front of a slot it does not fit is no longer taken for that recipe.
- WoW: Forever: "+5 agi to back" now alerts your enchanter with the cloak enchant. "LF 60 armor back" does not.
- WoW: Forever: "LF 65sp on staff" now alerts your enchanter with the weapon enchant. "WTB 65 sp sword" still goes to your smith.
- WoW: Forever: enchants for one school of magic, such as "20 nature gloves" or "20 holy dmg on gloves", now alert your enchanter when you know that enchant.
- Fixed: on WoW: Forever, "pst offer" behind an item you cannot make no longer makes it alert.
- Fixed: "need to skill up" in a crafter's ad no longer counts as a request. An ad with another request word, such as "any" or "looking", still alerts.
- Craft Alert now listens in General by default. If you already use Craft Alert, the update turns General on once. To turn it off again, untick "General" in Settings → General: it then stays off.
- Craft Alert now also listens to /say: a player near you who says "LF plate belt" makes an alert like a Trade line does. It is on by default; turn it off with "Say" in Settings → General. Like yells, it counts only where you have Trade chat, unless "Only where Trade chat exists" is off.
- WoW: Forever: requests in "Trade (Local)" now alert too, with the same switch as Trade.
- Fixed: "LF crafter torch of light" no longer alerts your tailor because the customer wears cloth. The guess from the customer's armor is for a plain "LF crafter" only.
- Fixed: raid ads such as "Need 3 tanks 3 healers" no longer alert because of an item in their loot rules, such as "1 bag HR".
- A request for two armor pieces, such as "LFC plate boots helm", now alerts when you can craft at least one of them.
- Fixed: "LF robe and bag" or "LF cloak and gloves" made no alert when Craft Alert knew the customer's class. It now alerts your tailor whatever class they play.
- Fixed: "my gloves and cloak enchanted" now alerts your enchanter instead of your tailor, and "mats in my bags" is no request for a bag. Neither is "tip in bags", "got mats in bank and bags", "my bags have the mats" or "bags are full". "My bag is full, need a new one", "bags are full, need 2" and "anyone trading bags?" still alert your tailor, and so does "LF crafter, i have bag mats".
- Fixed: "back in 5", "ring me" or "head to you" behind a request such as "LF robe" no longer hides it.
- Fixed: a request for two items by name, such as "LF Runecloth Boots and Runecloth Gloves", made no alert at all.
- "LF bags", "LF cloaks", "LFC plate wrists" and other plurals now alert like the single word does.
- Fixed: greeting one of a customer's requests no longer marks their newest request greeted too.
- Fixed: requests from a Battle.net community no longer make a lead, since there is no character to whisper.
- Unticking Craft Alert in Whisper Messenger now brings Craft Alert's own button back, and ticking it again brings back the notes in your customers' chats. With an older Whisper Messenger this happens at the next lead or zone change instead of at once.
- Fixed: the leads key and /ca close Craft Alert's own window when it is open, instead of opening the Whisper Messenger tab next to it.
- Fixed: an open alert now follows the customer's new wording when they repeat a request.
- Fixed: dragging the alert, the button or the window no longer leaves it stuck to the mouse when it closes mid-drag.
- Fixed: the X of the CraftScan import question now works in combat.
- Fixed: a profession note is saved when you pick another profession without pressing Enter first.
- Fixed: the recipe list on the Crafters page starts at the top again after a search or another choice.
- Fixed: a character you imported and later log in on counts as your own, so it is exported and a new import no longer replaces it.
- Accounts with very many recipes can now be exported and imported. Both accounts need this version.
- WoW: Forever: a request that clearly asks only for recipes none of your enabled characters can make no longer alerts, such as "LF enchanter crusader" when nobody knows Crusader. Open each profession window once after the update. When Craft Alert is not sure, it still alerts. The line at the top of the leads window counts the lines silenced today; hover over it to read the newest ones, so you can check that no good request was lost. `/ca silenced` lists the last 20 of the last day. English game clients only.

## [1.0.10] - 2026-12-22

- Craft Alert now also listens to yells: someone near you yelling "LF plate belt" makes an alert like a Trade line does. It is on by default; turn it off with "Yell" in Settings → General. Like the other channels, yells count only where you have Trade chat, unless "Only where Trade chat exists" is off.

## [1.0.9] - 2026-12-16

- Fixed: on WoW: Forever, the game listed Craft Alert as incompatible after the last update.

## [1.0.8] - 2026-12-16

- Updated for the latest World of Warcraft patch (interface 16001 → 16002).

## [1.0.7] - 2026-12-10

- On Forever and Classic, clicking a lead's alert on the Whisper Messenger button now fills in the customer's zone on the lead too, without a second click on the lead. Needs Whisper Messenger's "Look up players with /who" option on. When Whisper Messenger looked the customer up only a moment ago, it skips the lookup, so click the lead to fill in the zone.

## [1.0.6] - 2026-12-03

- Updated for the latest World of Warcraft patch (interface 120105 → 120107).

## [1.0.5] - 2026-11-12

- Clicking a lead's alert on the Whisper Messenger button now also looks up the customer, so their level, class and zone show in the chat. Needs the latest Whisper Messenger.

## [1.0.4] - 2026-11-08

- With the latest Whisper Messenger, Craft Alert now appears by name in its "Allow addon integration" list, with its own checkbox. Needs the latest Whisper Messenger.
- Fixed: in Whisper Messenger's narrow window, the lead list no longer hides leads behind its background.
- With the latest Whisper Messenger, Craft Alert's page stays on one screen while the window is compact, even if you drag it wider.

## [1.0.3] - 2026-11-07

- With Whisper Messenger's Window animation turned off, Craft Alert's pages in the Whisper Messenger window no longer slide. Needs the latest Whisper Messenger.
- Fixed: Clicking an alert on the Whisper Messenger button to send your greeting no longer opens the messenger when its "Auto-open on outgoing whisper" option is off. Needs the latest Whisper Messenger.
- In Whisper Messenger's compact window, Craft Alert's page now fits the narrow window: tap a lead to see its details, and use the back arrow to return.

## [1.0.2] - 2026-11-06

- WoW: Forever and Classic: while you stand in a capital, a request that names only another capital ("LF enchanter in Org" when you're in Undercity) no longer alerts. Short names like org, uc, tb, sw or if count after "in", "at", "to", "from", "near" or "@"; full city names count anywhere. Turn it off with "Hide askers in another capital" in Settings → General.
- WoW: Forever and Classic: left-click a lead to see where its asker is. Craft Alert asks /who quietly, without opening the Who window, and the lead shows "in Orgrimmar", in red when that's another capital.
- New greeting tag `{city}`: "I'm in Undercity." while you stand in a capital, nothing anywhere else. New default greetings on Forever and Classic end with it. Greetings you already have stay as they are: add `{city}` yourself, or clear a greeting's box in Settings → Greetings to get the new default.

## [1.0.1] - 2026-11-05

- Characters on another realm no longer get alerts or greetings unless Craft Alert knows they're connected to your realm. To turn one back on, pick it on the Crafters page and turn on "Listen for this character".
- Names show a realm only when it matters, and never on WoW: Forever.
- The main crafter is now one per profession in each group of realms.

## [1.0.0] - 2026-10-30

- First release. Craft Alert watches chat for people asking for something one of your characters can craft and lets you greet them with one click. One folder works on Retail, WoW: Forever and the Classic flavors (Era, TBC Anniversary, Wrath, Cata, Mists of Pandaria).
- Open each profession window once and Craft Alert knows that character's recipes, across every character on the account. On Era and TBC that includes Enchanting's craft window.
- Recipes from older expansions start muted: Craft Alert alerts only for the newest expansion's recipes of each profession, and when you first open a profession after a new expansion it switches to that one (your own mutes for that profession are replaced, and a chat line says so). "Only <expansion>" on the Crafters page does the same on demand.
- A recipe you learn while playing matches right away. On Classic it matches by name until you next open its profession window, which stores it for good.
- Reading profession windows and building the recipe list happen in the background, a little each frame, without stalling the game.
- Craft Alert listens in Trade and Services by default; General, LookingForGroup, Guild and Communities can be turned on where the game has them. "Only where Trade chat exists" keeps it listening wherever you have the Trade channel.
- Requests are matched by item and recipe links, written item names, slot and armor words ("LF plate belt"), and profession words ("LF enchanter", "bs", "jc", "jewelcraft", "leatherwork", "insc"). A line needs a request word: LF, LFC, LFRC, WTB, WTC, need, looking, anyone and a few more by default. Edit the request words and add your own slang in Settings → Keywords.
- "Recraft", "recrafter" and "recrafting" work like "crafter", "leg" works like "legs", "off hand" and "off-hand" name the off hand, and "enchs" names Enchanting.
- A line that names two slots matches either one.
- A request that names a slot without an armor type ("LF belt", "LF head crafter") uses the asker's class, enchant requests excepted: a warrior's request alerts only for plate, a mage's only for cloth. On Forever and Classic the class is read as max level (a level 30 hunter counts as mail).
- A bare "LF crafter" alerts the profession that makes the asker's armor: Blacksmithing for plate, Leatherworking for mail and leather, Tailoring for cloth. It needs profession-word alerts on, and only works for a line that names nothing else: "LF crafter for flask" or "LF crafter, ring" makes no armor guess.
- Ads are left alone: lines with WTS, LFW or "selling", lines with "/w me" but none of LF, LFC, LFRC, WTB or WTC, and "LF work" (but not "LF work order") make no alert. "Trinket" on its own picks no profession; name the trinket instead.
- A toast pops up beside the launcher, on the side facing the middle of the screen, when someone asks for something you can craft. It says what they want and which of your characters can craft it (an alt by name, in its class colour), shows their whole message with item and recipe links you can hover, and what matched in its tooltip. Left-click to greet them, shift-click to edit the greeting first, ctrl-click for an empty whisper, right-click to dismiss; a click on a link only opens the link. A newer request replaces the shown one and counts "+N more". Dragging the toast moves the launcher.
- The launcher, a ring with your profession's icon (a bell when Craft Alert knows none yet), opens the leads window and shows, in a gold badge on its ring, how many leads you have not looked at or greeted. It glows when you hover it and pulses when a new lead arrives. It is lit while Craft Alert is listening and dim while it is paused; hover it to see why. It can hide itself while there are no leads.
- The leads window lists every open request on the left, newest first: the customer in their class colour, how long ago they asked, what they want, a dot for leads you have not looked at, and a check once greeted. Left-click a lead to see it, right-click to dismiss it; hover it for the customer's latest chat line. "Clear all" over the list dismisses every lead at once.
- The right side shows the selected lead in full: the customer, their class, channel and time, what they want, their message with hoverable links, what matched, which of your characters can craft it (in class colour, with its quality rank), whether they are on a realm you can't send a crafting order to, and the greeting that will be sent. Greet, Whisper and Dismiss buttons sit at the bottom; shift-click Greet to edit the greeting first.
- Your main crafter for a profession wins ties over the character you're playing. Choose it from a lead: left-click its crafters.
- The top of the leads list counts today's requests seen, greeted and replied to (and, on Retail, orders filled); hover it for the last 7 days. On Retail, filling a crafting order for someone you greeted in the last day counts as an order filled.
- Back from AFK, one toast says how many requests you could craft came in while you were away and how many of them expired. Left-click it to open the leads, right-click to dismiss it.
- Drag the leads window, resize it from its corner (an outline shows the new size until you let go), and close it with Escape. It keeps one size for the leads and the settings, at least 720×420.
- With WhisperMessenger installed, Craft Alert moves into it: the leads get their own tab with a count of unseen leads, the toast shows as WhisperMessenger's preview with the customer's chat line and which of your characters can craft it, greetings open as WhisperMessenger conversations, and each customer's conversation shows a line about their request. In its Craft Alert panel, a lead's dot turns pink while its customer has a whisper you have not read.
- Key bindings (under Craft Alert): greet the latest lead, dismiss it, show or hide the leads window.
- Settings open with the gear on the leads window's title bar (it turns into a back arrow) or `/ca config`. General: turn Craft Alert, each channel and profession-word alerts on or off. Alerts: alert sound, taskbar flash, toast time, lead timeout, hiding the launcher and window opacity. Greetings: edit the four greetings with a live preview and a note per profession. Keywords: request words and extra slang. Test: try a trade line.
- Settings → Crafters: turn your characters on or off or remove them, pick a main crafter per profession, choose whether unbound items (materials, potions, gems) count, and mute single recipes or all of them at once. Recipes show in their item's rarity colour, can be searched and narrowed to the current expansion, and hovering one shows its profession, which of your characters know it, and whether it is muted.
- On Retail and Forever, each recipe you know in your own profession window has Craft Alert's speaker at its right end: click it to mute or unmute alerts for that recipe and all its ranks without selecting the row. "Bell markers on recipe rows" in Settings → General turns the speakers off.
- On the Classic flavors the speaker sits on each recipe Craft Alert knows in your own profession window, and on Era and TBC in Enchanting's craft window too. A click mutes or unmutes that recipe without selecting the row, and the same setting turns the speakers off.
- Settings → Linked accounts: copy this account's crafters as one string and paste it into Craft Alert on your other Battle.net account, so leads there can name the crafters you have here. Importing again updates them and keeps your choices for them; the page lists the characters you imported and when.
- On Retail, if CraftScan is installed, Craft Alert offers once at login to bring over this account's CraftScan characters, recipes (the ones CraftScan isn't scanning come in muted) and greetings. What Craft Alert already has stays as it is. Settings → Linked accounts has the same import as a button.
- Slash commands: `/ca` shows or hides the leads window, `/ca config` opens the settings, `/ca test <a trade line>` tries a trade line (see below), and `/ca perf` times the chat scan and reports every minute until you run it again.
- `/ca test <a trade line>` sends the line through the real path, prints what matched, why, who would answer and the greeting, and makes a real test lead (customer `Test0`, or `Test1` to `Test6` with `x<N>`), so you can try the toast, clicks and keybinds alone. It works only where a real Trade line would (where Trade chat exists, Trade on). Greetings and whispers are dry runs: they print "Test, would ..." and send nothing. `as <class>` sets the test customer's class (`/ca test as warrior LF belt`; your own class when you name none), and `/ca test reply` fakes the customer's reply. Test leads are dropped at your next login or `/reload`.
- Craft Alert starts by itself when you log in: one chat line says whether it is listening (and in which channels) or why it is paused, another names the professions you still need to open once, and a first install suggests a `/ca test` line to try.
- It never whispers on its own: every greeting comes from your click or key binding. When you are AFK, greet more than six times in a minute, greet the same lead twice or click a lead that just appeared, the greeting opens in the chat box for you to send instead.
- Ignoring someone removes their open leads, also the ones saved from your last session, and their later requests make none.
- Craft Alert turns itself off in any instance (dungeons, raids, battlegrounds, arenas, delves): no scanning, no alerts, the launcher, toast and leads window are hidden, and `/ca` and the key bindings only print "Off in instances; it works again when you leave." In WhisperMessenger, Craft Alert's panel goes from its settings back to the leads as you enter, and the gear won't open the settings there. It comes back when you leave.
- Craft Alert uses its own tooltip and stays out of Blizzard's frames, so Mythic+ "execution tainted by 'CraftAlert'" errors aren't blamed on it.
