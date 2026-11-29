# OrderHallExport (Legion 7.x)

Saves your order hall and artifact progress so **ReminderApp** can show it and remind you when things finish.

## What it records (per character)

- Work orders, including **Artifact Research Notes** (queue, ready count, time left)
- Class hall research (talent being researched and its time left)
- Missions in progress (rewards and champions), plus available missions
- Champions and troops
- Artifact: traits, unspent AP, Artifact Knowledge level, research notes in your bags
- Order Resources, Nethershards, Legionfall War Supplies, Veiled Argunite and other currencies

## Install

1. Copy this `OrderHallExport` folder into `<WoW>\Interface\AddOns\`.
2. Log in and make sure the addon is enabled. If your server's client reports "out of date", tick *Load out of date AddOns*.
3. Log in. You don't need to open anything.

The addon takes its snapshot **at login** (and on /reload). The server sends order hall data some time after login, so for up to 5 minutes the addon asks for it every 3 seconds and snapshots again, until every section has arrived.
Class hall research is the slowest. The talent tree itself is there right away, but which talents you picked and what's researching can take a while.
The addon waits for that part and never replaces saved research progress with a bare tree.
It reads Artifact Knowledge fresh every login by briefly opening your equipped artifact in the background (the window stays closed).
It takes one more snapshot **at logout** to catch what changed during the session (new work orders queued, missions started).
Then WoW writes everything to disk, and ReminderApp picks it up from there.

At logout the server's order hall data may already be gone, so the logout snapshot only saves what the server still returns.
It never replaces saved data with an empty list. In the worst case you keep the login snapshot.
To be sure a change gets saved, type `/ohx` before logging out.

`/ohx` prints a summary and a status line per section (`ok` or `waiting for server`), based only on what arrived this session.
If something stays on `waiting for server`, opening the class hall map (the button on the minimap) usually triggers it.

The file ends up at `<WoW>\WTF\Account\<ACCOUNT>\SavedVariables\OrderHallExport.lua`.

## ReminderApp

Click **Order Hall...** (or *Order Hall* in the tray menu), then **Vælg WoW-mappe...** and pick your WoW folder.
The app finds the file and reloads it automatically whenever WoW writes it.

Anything still in progress becomes a reminder (text starting with `WoW:`):

| In game | Reminder due |
| --- | --- |
| Artifact Research Notes | when the next note is ready |
| Other work orders (troops etc.) | when the whole queue is done |
| Class hall research | when the research finishes |
| Missions | when the last running mission finishes |

Snoozing or marking a reminder done sticks until the game reports a new time.
A reminder closes itself once that item no longer shows up in the snapshot.
