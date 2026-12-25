# How Next Up works

## The parts

- `Sources/NextUpCore` reads the files and holds the rules. It has no interface.
- `Sources/NextUp` is the app.
- `Sources/nextup-check` prints the same list as text.
- `Tests` holds the tests for the rules.

There are no outside libraries.

    swift test                        # run the tests
    swift run nextup-check            # print the current list
    swift run nextup-check --day      # also print what each session did today
    swift run nextup-check --watch 10 # for ten minutes, print each session that changes sides
    scripts/build_app.sh --install    # build the app and move it to ~/Applications

## Whose turn it is

For a Claude session, the first rule that fits decides:

1. The live file in `~/.claude/sessions` says that the session waits for a permission or an answer. It's your turn.
2. The live file says it is busy, and its process still runs. It's the agent's turn.
3. The Claude app stored a question with the last message. It's your turn.
4. There is a question card that nobody answered. It's your turn.
5. The last message ends with a question. It's your turn. Greetings such as "What can I help with?" don't count.

Codex threads come from `~/.codex` and follow rules 2 and 5.

Sessions that were quiet for more than seven days, archived sessions and questions you already answered are left out.

None of these files is documented, so an update of Claude or Codex can change them. The panel must then say that it
can't read them. It must never show zero when it doesn't know.

## After the agent has stopped

An agent can end its turn while a helper or a command goes on. Claude calls such a session idle, so Next Up checks for
itself:

- A helper runs until its `subagents/agent-….meta.json` says `finished`, or until it has written nothing for 12 minutes.
- A command runs while the session's process has a child that writes to a file called `tasks/….output`.

The session then stays with the agents and doesn't count in the menu bar. After two hours with only a command, its row
moves to the end of the list. If the agent also asked something, the row stays yours and says what still runs. This
doesn't work for Codex yet.

## The Today view

A day starts at 4 in the morning. Work and waits come from the transcripts. The end of each row comes from the live list.

- Rows stand in the order in which the sessions first worked. A session that did nothing today is left out.
- Breaks of up to 10 minutes don't cut a bar. The total at the top counts only real work.
- Waits that are over stay empty.
- More than 90 minutes without any work becomes a narrow gap, marked "···". A few minutes of work before such a gap are
  left out.
- An agent counts as quiet after 12 minutes without writing anything, its helpers included. After the Mac wakes up, the
  12 minutes start again.

## Staying light

The app runs all day, so it should do nothing that nobody needs.

- macOS tells it which files have changed, and only those are read. Once a minute it looks at all of them, in case
  something was missed.
- Transcripts can be hundreds of megabytes. `Growing` reads the end once, and after that only the new lines.
- While the panel is closed, only the number in the menu bar is kept up to date. The rows don't exist, the devices aren't
  asked, and the notes are read every ten minutes.
- While the screen is off, nothing is read.
- Text patterns are built once and kept. In Swift, building one takes longer than using it.
- `MallocSpaceEfficient` in the app's `Info.plist` makes macOS take freed memory back. It roughly halves the memory.

## Headset and phone

Next Up asks the adb server on this Mac which devices are connected. It never starts or stops that server, because
other programs may be using it.

## Trying the panel

`NextUp --debug --aside --store some/folder` opens the panel beside the screen, leaves the keyboard alone and keeps its
files apart from yours. Then send it commands:

    swift scripts/poke.swift toggle
    swift scripts/poke.swift today
    swift scripts/poke.swift click 200 400
    swift scripts/poke.swift shot picture.png

The other commands are in `obey` in `Sources/NextUp/App.swift`. `screen off` and `screen on` pretend that the screen
went dark. `--still` turns motion off, `--no-room` pretends that the menu bar is full, and `--closed` starts the app
without opening the panel.

## Making a release

    scripts/package.sh

This builds the app for Apple silicon and Intel and makes `build/Next-Up-<version>.dmg`. The version is at the top of
`scripts/build_app.sh`. `scripts/release/window.swift` draws the install window and writes its layout.

The app isn't signed with an Apple Developer ID, so macOS stops it on other Macs until people allow it.

## The pictures

The pictures in the README use invented content from `Sample` in `Sources/NextUp/Render.swift`. Keep real sessions out
of it. To draw them again after a change:

    swift build
    for look in light dark; do
      .build/debug/NextUp --render docs/pictures/list-$look.png --scene --$look
      .build/debug/NextUp --render docs/pictures/today-$look.png --scene --$look --today
      .build/debug/NextUp --render docs/pictures/headset-$look.png --scene --$look --place headset
    done
