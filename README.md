# Next Up

Next Up is a small Mac app that sits in the menu bar. It shows which of your Claude Code and Codex sessions have stopped
and are waiting for an answer from you.

**[Download Next Up for Mac](https://github.com/nothing-all-glitch/next-up/releases/latest)** (macOS 26 or newer)

When you run several sessions at once, it's easy to miss that one of them asked you something an hour ago. Next Up puts
all the open questions in one list. The number in the menu bar tells you how many there are.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/list-dark.png">
    <img src="docs/pictures/list-light.png" width="480" alt="The Next Up panel under the menu bar. Four sessions wait for an answer, and three others are still working.">
  </picture>
</p>

The projects and questions in these pictures are made up.

## What you see

**The top part is your turn.** Each row is a session that stopped with a question, and how long it has been waiting.
Click a row to open it, then click **Open in Claude** to go to that session. If you can't deal with it now, click
**Tomorrow** and it comes back at 9 in the morning.

**The bottom part is not your turn.** These sessions are still busy, so you can leave them alone. A session also stays
here when its agent has stopped but a helper or a command is still running.

**The three tabs are about where you need to be.** Some things need you at the Mac. Others need a VR headset on your
head or a phone in your hand. If you don't use a headset or a phone, you can ignore those two tabs.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/headset-dark.png">
    <img src="docs/pictures/headset-light.png" width="480" alt="The Headset tab, with two things to try in VR and a line that says the headset is connected.">
  </picture>
</p>

## Your day at a glance

Click **Today** to see what every session did since 4 in the morning.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/today-dark.png">
    <img src="docs/pictures/today-light.png" width="480" alt="The Today view. Each session has one row with bars for the times when it worked.">
  </picture>
</p>

- A thick bar means the agent was working.
- A yellow line with a dot means it is waiting for you now. The time next to it says for how long.
- A thin line means that only a command was running, or that the agent had gone silent.

Move the pointer over the bars to see what was going on at that moment. Click a row to open the session.

## Install it

You need macOS 26 or newer, and the Claude app for Mac, the Codex app, or both.

1. Download the `.dmg` file from the [latest release](https://github.com/nothing-all-glitch/next-up/releases/latest).
2. Open it and drag Next Up to Applications.
3. Open Next Up from your Applications folder.

**The first time, macOS will stop it.** It says that it can't check the app, because Next Up isn't registered with
Apple. You need to allow it once:

1. Click **Done** in that message.
2. Open System Settings and choose **Privacy & Security**.
3. Scroll down to Security. Beside the line about Next Up, click **Open Anyway**.
4. Confirm it, and enter your password if macOS asks for it.

The button is there for about an hour after you tried to open the app. If it's gone, open the app again. If you would
rather not allow it, you can [build the app yourself](#build-it-yourself).

Next Up has no icon in the Dock. Look for the small folder tab in the menu bar. To start it every time you log in,
right-click the tab and choose **Open at Login**.

To remove Next Up, right-click the tab, choose **Quit Next Up**, and move the app to the Trash.

## Keys

| Key | What it does |
|---|---|
| Up, Down | Go to another row |
| Return | Open the session or the notes |
| T | Move the row to tomorrow |
| Z | Bring back the last row you moved |
| Left, Right | Change the tab, or move through the day in Today |
| D | Show Today, or go back to the list |
| Esc | Close the panel, or go back from Today |

You can also swipe a row to the right to move it to tomorrow.

## Add your own notes

Next Up can also show things you wrote down for yourself. Put a file called `STATE.md` in a project folder, with a list
like this:

```
## Waiting on the owner

- Choose a photo for the home page
- Try the alarm on the phone
- Walk through the museum with the headset on
```

A line with the word "phone" goes to the phone tab, and a line with "headset" goes to the headset tab. Everything else
goes to the Mac tab. Notes don't count in the menu bar number, because no agent is waiting for them.

Next Up looks for these files in `Desktop/Development` in your home folder. If your projects are somewhere else, tell it
where. For a folder called `Code`, run this line in Terminal, then quit Next Up and open it again:

```
defaults write local.nextup.app projects ~/Code
```

macOS may ask if Next Up can read that folder. If you say no, the sessions still work.

To give a project a nicer name, make a file called `names.json` in `~/Library/Application Support/Next Up`:

```
{ "choir-site-v2": "Choir Website" }
```

## What it does with your data

Next Up reads files that Claude and Codex already keep on your Mac. It never changes them and sends nothing over the
internet.

It saves only two small files of its own, in `~/Library/Application Support/Next Up`. One remembers what you moved to
tomorrow. The other remembers if you already know where to find the app.

## What it can't do

- It doesn't show Claude sessions that you started in a terminal, only those in the Claude app.
- It can't see when Codex stops to ask for your approval, because Codex doesn't write that down.
- Claude and Codex can change their files in an update. If that happens, Next Up says that it can't read them, and it
  needs a fix.

## If you can't find it

Open Next Up again from Spotlight (Cmd+Space). The panel opens even if the menu bar is full and there is no room for
the tab.

## Build it yourself

You need Xcode 26 or newer. Open Terminal and run these lines:

```
git clone https://github.com/nothing-all-glitch/next-up.git
cd next-up
scripts/build_app.sh --install
open ~/Applications/"Next Up.app"
```

This puts the app in the Applications folder inside your home folder. macOS doesn't stop an app that was built on the
same Mac.

## For developers

[How it works](docs/how-it-works.md) explains how the app decides whose turn it is, and how to test it.

## License

Next Up is free to use, change and share under the [MIT license](LICENSE). Keep the copyright notice when you do.
