# Guildy

<img src="https://raw.githubusercontent.com/svengabr/Guildy/main/media/logo.png" alt="Guildy logo" width="128">

Guildy is a guild window addon for World of Warcraft: Forever.

On WoW Forever I almost never opened the guild window. It has a chat and a plain list, and I rarely needed either. Guildy is what I built to change that. Press **J** and you land in the guild chat, with tabs next to it for members, professions and guild records.

It runs inside Blizzard's own guild window and keeps Blizzard's look. It comes in English, German, French, Spanish, Russian, Ukrainian, Brazilian Portuguese and Korean.

![Guildy chat](https://raw.githubusercontent.com/svengabr/Guildy/main/media/gallery/01-chat.jpg)

More screenshots are in the gallery on [CurseForge](https://www.curseforge.com/wow/addons/guildy).

## The tabs

| Tab | What it shows |
| --- | --- |
| Chat | Guild and officer chat with times and a mark for what's new since your last login. Next to it, everyone who is online, the guild master and officers with Blizzard's crown. |
| Members | Search, filter and sort the roster. Alts can hang under their main (set one by hand where the notes get it wrong), and you arrange the columns right at their headings: order, width, which ones show. |
| Overview | A census: classes, levels and professions of the members who were online lately. Once the guild is level 60 it switches to an endgame view: an activity score, what the guild did this month, item levels and raids. |
| Professions | Who has which profession, with skill, specialization and recipes, and whose transmute or Mooncloth is ready today. The search answers "who can make Elixir of Lion's Strength?". |
| Hall of Fame | Guild records from Forever's character statistics: kills, quests, deaths (including by Hogger), gold, dungeons, reputation and PvP. A Fun page hands out silly titles (Extra crispy, Commitment issues, Permanent resident ...) and milestone badges such as Gravity's loyalty card, which also show on the character page. Each page is yours to arrange: which boxes, where and how large, which totals and titles. Officers can set the arrangement they see as the guild standard, which members get as their default. |
| Ranks | Every rank with its members and permissions. The guild master edits them right there. |
| Events | Guild calendar events, sign-ups, roles and reminders. Organizers can invite individual players and confirm a raid roster. |
| Bank | The guild bank for everyone in the guild: gold over 30 days, what lies in the tabs and since when, and a ledger of every deposit, withdrawal and repair that you can copy into a spreadsheet. Read whenever a Guildy user opens the bank at a guild banker. |
| Blacklist | Players your guild wants to be warned about, of either faction: kill on sight, ninja looters, insults, scammers. Shared with every Guildy user in the guild; anyone adds, officers remove (and you remove what you added yourself). When a listed player shows up, joins your group, whispers you or wants to trade, Guildy warns you in chat. |
| Info & log | Message of the day, guild information and the guild log, with a line where the news since your last visit ends. After logging in, a window sums up what happened while you were away. |
| Communities | Your communities with their chat and members. Works without a guild too. |

Click a member for their character page: the character in its gear, every slot with enchantment and item level, the activity score and how it is made, member since, alts and professions. "Upgrades from the guild" lists better pieces a guild member can craft for them, rated for their talent spec, with the crafter one click away. Inviting, removing, ranks and notes all work from Guildy's window. Your own notes on members ("met in Strat", "from the Discord") stay on your computer and are never shared.

## Organizing a raid

Choose **Events → New event → Require confirmation**. Leave **Lock event** unchecked while people sign up. You can also enable confirmation when editing an existing event. Ordinary events keep their usual sign-up rules.

Members can sign up in Guildy or Blizzard's calendar. **Pending** includes guild sign-ups and guests who answered Available. Anyone the calendar lets edit the event can choose **Confirm** beside a name or move a confirmed player to **Standby**. Only confirmed players count toward the roster and its role totals. Right-click a name for other calendar statuses and roles. Locking the event closes sign-ups and keeps the roster.

Select the saved event and click **Invite**. Enter a character's first and last name.

- **Whisper** sends an online guildmate the event name and server time. Guild members already have access to the event. Guildy adds an **Open** link when it recognizes the invitation. If the guild window is closed, click the link and press **J**.
- **Invite guest** asks Blizzard's calendar to invite someone outside the guild. Calendar restrictions still apply.

Invitations leave the decision to sign up with the player. The separate **Invite to group** action on a name is for forming the party or raid.

The calendar stores the roster. For events that require confirmation, Guildy puts `[Guildy:R]` on the first line of the description, leaving 244 characters for your text. Leave that line in place if you edit the event in Blizzard's calendar. Guildy hides the marker in its editor and still recognizes the longer marker on existing events. Older versions can still sign up but show their usual combined count.

## Where the data comes from

An addon can only read its own character, so Guildy collects the rest.

Professions come from your own profession windows (open each one once), from other Guildy users in the guild, from profession links you click in chat and from guild notes like "Herb/Alch". One button in the professions tab also reads the recipe books of members who are online. Cooldowns can't be read from anyone else, so only Guildy users share theirs.

The Hall of Fame, the activity score, gear and talents use your own character, guild members you target, hover or inspect nearby, and what other Guildy users share and pass on. Gear and talents travel between Guildy users from version 1.8 on. The more members use Guildy, the faster the pages fill up.

## Getting started

1. Install it and press **J**.
2. Open each of your profession windows once.

If you disable Guildy, you get Blizzard's window back as it was.

## Feedback

Bugs and wishes go to the [issues](https://github.com/svengabr/Guildy/issues), or send me a DM on [CurseForge](https://www.curseforge.com/members/conoar). I'm especially glad to hear from officers of bigger guilds, because my own guild has about a hundred members and I can't test every size myself. If Guildy stutters for you, type `/guildy perf on`, play a bit, then `/guildy perf` and attach the report, together with what `/guildy cpu` prints.

## About me

I'm Sven. I've been a software developer for over 20 years, and I write and maintain my World of Warcraft addons in my free time. They are free and open source, and they will stay that way.

## Support

Guildy is free and stays free. If it made your game a bit nicer, you can [buy me a coffee](https://buymeacoffee.com/conoar) or send something via [PayPal](https://paypal.me/svengabr).

## License

GPL-3.0-or-later · Source: https://github.com/svengabr/Guildy
