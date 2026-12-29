# Notchyard

Notchyard turns the MacBook notch into a small control centre: music, calendar, shelf, timers, system status and more.

It is an independent fork of [Boring Notch](https://github.com/TheBoredTeam/boring.notch). It is not affiliated with or endorsed by TheBoredTeam or the Boring Notch developers. Please don't report Notchyard problems to them; use this repository's [issues](https://github.com/lovinmaxwell/boring.notch/issues) instead.

## Why this fork exists

Boring Notch has many pull requests from its community waiting for review. On 2026-12-29 there were 202 open pull requests upstream. Two pull requests had been merged in the two months since 2026-10-28, while 79 new ones were opened in the same period.

The upstream project is still active and its maintainers decide what fits their app. Notchyard is an experiment in the other direction: it merges all of those open pull requests into one build, so their authors' work can be used and tested now. Every pull request is its own merge commit named after it. Where two pull requests did the same thing, one was kept and the useful parts of the other were folded into it. Only a few were left out, for security reasons, because they need the App Sandbox turned off, or because they were drafts that could not be combined with the rest.

If a feature here interests you, the best place for it in the long run is still the original pull request upstream.

## Features

Everything from Boring Notch, plus the merged community work. Many additions are off by default and can be turned on in Settings.

- **Music:** Now Playing with Apple Music, Spotify, YouTube Music (app and an optional browser extension), Kaset, LX Music and browsers; synced lyrics in the open and closed notch, word-by-word lyrics, an audio-reactive visualizer (real-time audio is only captured when you turn it on, and pauses while a full-screen app hides the notch; click the animated one to allow live sound), a Spotify queue and playlists, Apple Music's Playing Next list, per-app volume with a slider and mute for each app playing sound (also as a widget), Last.fm scrobbling, song links, browser tab switching, an option to hide Now Playing while the player app is in front, a button to pick which player to follow when two play at once, optional quick controls on the closed notch (hover the artwork to see the song, click the visualizer to play or pause), and bar, ring or wave styles for the visualizer beside the artwork.
- **Calendar:** month and year views, event links for Calendar, Fantastical and BusyCal, calendar colour dots, a timeline view, meeting live activities with one-click join, optional Google Calendar sign-in with your own client ID, adding events from the notch (title, date and time, length, calendar).
- **Shelf:** drag and drop with file promises, paste from the clipboard (⌘V or right-click), linked folders, image conversion, clear all; a Convert target that turns videos into MP4, MOV, GIF or sound only (M4A, WAV, AIFF, MP3 at a bitrate you pick), converts audio, images, PDFs and documents (TXT, PDF) on your Mac and puts the results on the Shelf, with progress in the notch; floating holders (shake or hold Shift while dragging) that keep files beside the pointer, several at once, each with Keep, AirDrop and Convert; an optional downloads activity that shows browser download progress and offers to open, reveal or shelve the finished file; optional video downloads from a copied link, with automatic quality and trimming (the app installs yt-dlp and ffmpeg into its own folder, checks their signatures and runs them confined).
- **Productivity:** clipboard history (search, filters for text, links, images, files and colours, your own categories, pinned items, a strip along the bottom of the screen with its own shortcut and arrow-key, Return and ⌘1–9 navigation, optional paste into the app you are using), a focus timer with app hiding, focus sounds and statistics, todos and daily planning, Apple Notes, screen time, screenshots with text recognition, a colour picker and GIF recording, an Apple Intelligence PDF summary, a website dock, Keep Awake.
- **To-dos and focus:** to-dos with favourites pinned to the top, due dates, an automatic archive and a to-dos window with a month calendar and a focus timer for each item; several countdown timers at once with scroll-wheel pickers, shown in the closed notch, with a Stop / Repeat card when one ends and an optional sound (a macOS sound or your own file); focus sounds can also play your own audio files.
- **Notes, scripts and reading:** quick notes saved on your Mac with a notes window for bold, italic, lists and checkboxes; a Scripts workspace, window and widget that run the scripts you put in Notchyard's Application Scripts folder and show their output; a Cue Reader that shows a script just under the notch near the camera with adjustable speed, text size and mirroring, and can follow your voice with on-device speech recognition.
- **Notifications and messages:** banners from the apps you pick appear in the notch, with a Notifications tab; optional message cards for Messages (reply from the notch, attach a file, open the chat) and for WhatsApp Desktop (sender, message and an Open Chat button), with sender photos from Contacts; close a card with the X or a sideways swipe.
- **System:** weather (Open-Meteo) for your location or a city you pick, with the day's high and low, Bluetooth accessory batteries including AirPods left/right/case, system stats, battery and power notices (optional fully charged and low battery notices with your own threshold, and a battery that turns yellow, then red, as it runs down), network activity, an icon, bar and value style for the inline volume and brightness indicator, external display brightness over DDC, a camera mirror tab, time and date tabs.
- **Colour reader:** hold something against the screen just under the camera and Notchyard reads its colour with the camera off: the screen lights it white, goes black for a moment to measure the room, and the True Tone light sensor measures what bounces back. Hex, RGB and OKLCH with one-click copy, a "Your colours" list shared with the colour picker (names, delete, CSV and JSON export) and a white paper calibration for each Mac. Readings are estimates. Needs a MacBook with True Tone and the lid open; off by default (Settings > Capture), and the screen flashes while it measures.
- **Look and feel:** tabs you can show or hide, adjustable notch size, Liquid Glass finishes, compact mode, tab swipes, separate delays for opening on hover and for closing after the pointer leaves.
- **Live activities:** an optional bubble beside the closed notch shows the next activity when several run at once.
- **Displays and full screen:** a notch on one display, the active one, all of them or the ones you choose; over full-screen apps the notch can hide everywhere, only for the media app, only on displays without a notch, or never, and each live activity (music, timer, meetings, notices, volume and brightness and more) can be allowed to show over full-screen apps.
- **Workspaces:** a Widgets workspace (a grid of small widgets you add, remove and reorder from the notch's right-click menu), workspace names and a Shelf file count in the switcher, an option to hide the switcher, and a recordable shortcut for each workspace.
- **Agents:** an Agents workspace for Claude Code and Codex (off by default; each agent connected with one click, your own hooks kept, and the agents work as usual when Notchyard is closed); an optional read-only source for the Codex desktop app that follows its tasks from the local Codex databases in a folder you choose, shown once when the hooks also report a task: sessions side by side with their project, status, current step and last reply; Allow, Deny or Always for permission requests, answers to questions and plan approval from the notch; replies typed into the session's Terminal or iTerm tab, or copied with its app brought forward; copy the last message or only its code; agent badges on the closed notch with a raised hand when one waits for you; an Advanced panel with every session's model, tokens, speed, context use and cost, its plan, subagents and the full command or change behind each step, and a list of completed sessions; token usage per day, agent and model with day, week, month and year totals and a cost estimate, read from the agents' local logs (opt-in); limits with reset times and whether your pace lasts, for Claude (from Claude Code's status line), Codex (from its local records) and GitHub Copilot (opt-in, labelled as an undocumented endpoint), with a ring on the closed notch and Not available for providers whose limits cannot be read; recent OpenCode sessions; a privacy mode that hides prompts and commands, automatically while macOS reports screen sharing.
- **Terminal:** an optional workspace with your login shell in the notch: colours, full-screen tools, scrollback, copy and paste, and typing in any keyboard layout or input method. The shell keeps running while you switch workspaces and closes when Notchyard quits.
- **Shortcuts:** an optional workspace and widget with your favourite Shortcuts as buttons, with optional text input.
- **Lock screen:** the notch can stay on the lock screen with a padlock that opens when you unlock, an optional unlock sound (a macOS sound or your own short file), and optional lock-screen widgets: a music card with play, pause and skip, and a row with the time, battery and your next event. Song titles, artwork and event names stay hidden while locked unless you allow them.
- **Security:** the helper that runs outside the App Sandbox only accepts its own app, and the app only talks to a helper signed like itself.
- **Extensions:** the upstream extension platform for live activities and tabs (library validation stays on, so only extensions signed by the same team load).

## Build from source

Requirements: macOS 15.6 or later and Xcode 26 or later.

```bash
git clone https://github.com/lovinmaxwell/boring.notch.git notchyard
cd notchyard
xcodebuild -downloadComponent MetalToolchain   # once; needed for the Liquid Glass shader
open boringNotch.xcodeproj
```

Select the `boringNotch` scheme and press Run. To build without signing from the command line:

```bash
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug \
  CODE_SIGNING_ALLOWED=NO build
```

Notchyard has its own bundle identifier, so it installs beside Boring Notch. Builds from source never check for updates; to update one, pull and build again. Published releases update themselves with Sparkle; how releases are made and signed is in [RELEASING.md](RELEASING.md).

## Security note

The merged pull requests come from many authors. Each was read before merging, and code that needed the App Sandbox off, ran shell commands or installed hooks without asking was left out or gated behind an opt-in setting. That is not a full security audit. Build it yourself and read the code if that matters to you.

## Licence

Notchyard is licensed under the [GNU General Public License v3.0](LICENSE), like Boring Notch. Third-party licences and attributions are in [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).

## Credits

Notchyard exists because of [Boring Notch](https://github.com/TheBoredTeam/boring.notch) and the people who build it. Thank you to TheBoredTeam and all [Boring Notch contributors](https://github.com/TheBoredTeam/boring.notch/graphs/contributors), especially [@Alexander5015](https://github.com/Alexander5015), [@theboringhumane](https://github.com/theboringhumane) and [@richardkunkli](https://github.com/richardkunkli), who made most of the commits.

If you like this app, please support the original project through the links on [its repository](https://github.com/TheBoredTeam/boring.notch).

The colour reader adapts the method and code of [nocamera](https://github.com/os6/nocamera/tree/8ba735699183468fe8ce8e969a29dd7aa392cb52) by Cody Collier (MIT licence, taken from commit `8ba7356`).

### Acknowledgements from Boring Notch

- **[MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter):** makes the Now Playing source work on macOS 15.4 and later.
- **[NotchDrop](https://github.com/Lakr233/NotchDrop):** instrumental in the first version of the Shelf.
- Icon credits for Boring Notch: [@maxtron95](https://github.com/maxtron95). Website credits: [@himanshhhhuv](https://github.com/himanshhhhuv).

### Merged pull request authors

These people wrote the upstream pull requests merged into Notchyard (links go to each pull request):

- [@0xbhavesh404dev](https://github.com/0xbhavesh404dev): [1856](https://github.com/TheBoredTeam/boring.notch/pull/1856)
- [@AarnavBaddam](https://github.com/AarnavBaddam): [1824](https://github.com/TheBoredTeam/boring.notch/pull/1824)
- [@adamly218](https://github.com/adamly218): [1759](https://github.com/TheBoredTeam/boring.notch/pull/1759)
- [@adarsh-crypto](https://github.com/adarsh-crypto): [1287](https://github.com/TheBoredTeam/boring.notch/pull/1287)
- [@ahmedido8090-art](https://github.com/ahmedido8090-art): [1769](https://github.com/TheBoredTeam/boring.notch/pull/1769)
- [@Al3Gr](https://github.com/Al3Gr): [560](https://github.com/TheBoredTeam/boring.notch/pull/560)
- [@Alexander5015](https://github.com/Alexander5015): [1401](https://github.com/TheBoredTeam/boring.notch/pull/1401), [1536](https://github.com/TheBoredTeam/boring.notch/pull/1536), [1539](https://github.com/TheBoredTeam/boring.notch/pull/1539), [1540](https://github.com/TheBoredTeam/boring.notch/pull/1540), [1542](https://github.com/TheBoredTeam/boring.notch/pull/1542), [1545](https://github.com/TheBoredTeam/boring.notch/pull/1545), [1546](https://github.com/TheBoredTeam/boring.notch/pull/1546), [1547](https://github.com/TheBoredTeam/boring.notch/pull/1547), [1548](https://github.com/TheBoredTeam/boring.notch/pull/1548), [1601](https://github.com/TheBoredTeam/boring.notch/pull/1601)
- [@AllenReder](https://github.com/AllenReder): [1698](https://github.com/TheBoredTeam/boring.notch/pull/1698)
- [@anuragkej](https://github.com/anuragkej): [1190](https://github.com/TheBoredTeam/boring.notch/pull/1190)
- [@arvindkumar1422](https://github.com/arvindkumar1422): [1138](https://github.com/TheBoredTeam/boring.notch/pull/1138)
- [@Asunazzz123](https://github.com/Asunazzz123): [1459](https://github.com/TheBoredTeam/boring.notch/pull/1459)
- [@asyncFlow-dad](https://github.com/asyncFlow-dad): [899](https://github.com/TheBoredTeam/boring.notch/pull/899)
- [@atharvyadav22](https://github.com/atharvyadav22): [1816](https://github.com/TheBoredTeam/boring.notch/pull/1816), [1821](https://github.com/TheBoredTeam/boring.notch/pull/1821)
- [@AustinPerfect](https://github.com/AustinPerfect): [1498](https://github.com/TheBoredTeam/boring.notch/pull/1498), [1500](https://github.com/TheBoredTeam/boring.notch/pull/1500)
- [@barissglc](https://github.com/barissglc): [1738](https://github.com/TheBoredTeam/boring.notch/pull/1738)
- [@bdriton13](https://github.com/bdriton13): [1717](https://github.com/TheBoredTeam/boring.notch/pull/1717), [1718](https://github.com/TheBoredTeam/boring.notch/pull/1718), [1719](https://github.com/TheBoredTeam/boring.notch/pull/1719), [1721](https://github.com/TheBoredTeam/boring.notch/pull/1721)
- [@benjaminfrombe](https://github.com/benjaminfrombe): [946](https://github.com/TheBoredTeam/boring.notch/pull/946)
- [@Bsanath27](https://github.com/Bsanath27): [1331](https://github.com/TheBoredTeam/boring.notch/pull/1331)
- [@Cuga77](https://github.com/Cuga77): [1711](https://github.com/TheBoredTeam/boring.notch/pull/1711)
- [@CYK16688](https://github.com/CYK16688): [1715](https://github.com/TheBoredTeam/boring.notch/pull/1715)
- [@d4rk-lucif3r](https://github.com/d4rk-lucif3r): [935](https://github.com/TheBoredTeam/boring.notch/pull/935)
- [@DeckardGer](https://github.com/DeckardGer): [1630](https://github.com/TheBoredTeam/boring.notch/pull/1630)
- [@dependabot[bot]](https://github.com/dependabot[bot]): [1149](https://github.com/TheBoredTeam/boring.notch/pull/1149), [1355](https://github.com/TheBoredTeam/boring.notch/pull/1355), [1451](https://github.com/TheBoredTeam/boring.notch/pull/1451), [1452](https://github.com/TheBoredTeam/boring.notch/pull/1452), [1453](https://github.com/TheBoredTeam/boring.notch/pull/1453), [1564](https://github.com/TheBoredTeam/boring.notch/pull/1564), [1787](https://github.com/TheBoredTeam/boring.notch/pull/1787), [1817](https://github.com/TheBoredTeam/boring.notch/pull/1817), [1818](https://github.com/TheBoredTeam/boring.notch/pull/1818), [1819](https://github.com/TheBoredTeam/boring.notch/pull/1819), [1850](https://github.com/TheBoredTeam/boring.notch/pull/1850), [1851](https://github.com/TheBoredTeam/boring.notch/pull/1851), [1852](https://github.com/TheBoredTeam/boring.notch/pull/1852)
- [@devmello](https://github.com/devmello): [1349](https://github.com/TheBoredTeam/boring.notch/pull/1349)
- [@devsticks](https://github.com/devsticks): [1448](https://github.com/TheBoredTeam/boring.notch/pull/1448)
- [@dhls201](https://github.com/dhls201): [1857](https://github.com/TheBoredTeam/boring.notch/pull/1857)
- [@DoogieWall](https://github.com/DoogieWall): [1301](https://github.com/TheBoredTeam/boring.notch/pull/1301)
- [@Dracvar06](https://github.com/Dracvar06): [1788](https://github.com/TheBoredTeam/boring.notch/pull/1788)
- [@dstn-idly](https://github.com/dstn-idly): [1350](https://github.com/TheBoredTeam/boring.notch/pull/1350)
- [@DynastyKids](https://github.com/DynastyKids): [1797](https://github.com/TheBoredTeam/boring.notch/pull/1797)
- [@Ebullioscopic](https://github.com/Ebullioscopic): [804](https://github.com/TheBoredTeam/boring.notch/pull/804)
- [@Frivox1](https://github.com/Frivox1): [1752](https://github.com/TheBoredTeam/boring.notch/pull/1752), [1753](https://github.com/TheBoredTeam/boring.notch/pull/1753)
- [@GilbertoST](https://github.com/GilbertoST): [1560](https://github.com/TheBoredTeam/boring.notch/pull/1560)
- [@github-actions[bot]](https://github.com/github-actions[bot]): [1745](https://github.com/TheBoredTeam/boring.notch/pull/1745)
- [@haappi](https://github.com/haappi): [1529](https://github.com/TheBoredTeam/boring.notch/pull/1529)
- [@HamzaKababji](https://github.com/HamzaKababji): [1804](https://github.com/TheBoredTeam/boring.notch/pull/1804)
- [@hartejsingh99-cloud](https://github.com/hartejsingh99-cloud): [1187](https://github.com/TheBoredTeam/boring.notch/pull/1187)
- [@Hitjack007](https://github.com/Hitjack007): [1311](https://github.com/TheBoredTeam/boring.notch/pull/1311)
- [@isjiajia01](https://github.com/isjiajia01): [1790](https://github.com/TheBoredTeam/boring.notch/pull/1790), [1791](https://github.com/TheBoredTeam/boring.notch/pull/1791)
- [@jaivik234](https://github.com/jaivik234): [1784](https://github.com/TheBoredTeam/boring.notch/pull/1784)
- [@Jay-D13](https://github.com/Jay-D13): [1031](https://github.com/TheBoredTeam/boring.notch/pull/1031)
- [@JayanshJ](https://github.com/JayanshJ): [1449](https://github.com/TheBoredTeam/boring.notch/pull/1449)
- [@Jcho526](https://github.com/Jcho526): [1300](https://github.com/TheBoredTeam/boring.notch/pull/1300)
- [@jerryhuangzq-lang](https://github.com/jerryhuangzq-lang): [1771](https://github.com/TheBoredTeam/boring.notch/pull/1771)
- [@Jesuiskoriel](https://github.com/Jesuiskoriel): [1145](https://github.com/TheBoredTeam/boring.notch/pull/1145)
- [@JohnnyC0rp](https://github.com/JohnnyC0rp): [1524](https://github.com/TheBoredTeam/boring.notch/pull/1524), [1525](https://github.com/TheBoredTeam/boring.notch/pull/1525), [1526](https://github.com/TheBoredTeam/boring.notch/pull/1526), [1527](https://github.com/TheBoredTeam/boring.notch/pull/1527), [1528](https://github.com/TheBoredTeam/boring.notch/pull/1528)
- [@kaan-gunes](https://github.com/kaan-gunes): [1847](https://github.com/TheBoredTeam/boring.notch/pull/1847)
- [@kasyan1337](https://github.com/kasyan1337): [1488](https://github.com/TheBoredTeam/boring.notch/pull/1488)
- [@kevinkiener](https://github.com/kevinkiener): [1822](https://github.com/TheBoredTeam/boring.notch/pull/1822)
- [@kevintheliao](https://github.com/kevintheliao): [1358](https://github.com/TheBoredTeam/boring.notch/pull/1358)
- [@korzhanov](https://github.com/korzhanov): [1731](https://github.com/TheBoredTeam/boring.notch/pull/1731)
- [@Kozmx](https://github.com/Kozmx): [1376](https://github.com/TheBoredTeam/boring.notch/pull/1376)
- [@kushagraagent47](https://github.com/kushagraagent47): [1165](https://github.com/TheBoredTeam/boring.notch/pull/1165)
- [@LacombeLouis](https://github.com/LacombeLouis): [956](https://github.com/TheBoredTeam/boring.notch/pull/956), [958](https://github.com/TheBoredTeam/boring.notch/pull/958)
- [@lasersushi](https://github.com/lasersushi): [1245](https://github.com/TheBoredTeam/boring.notch/pull/1245), [1246](https://github.com/TheBoredTeam/boring.notch/pull/1246), [1247](https://github.com/TheBoredTeam/boring.notch/pull/1247), [1250](https://github.com/TheBoredTeam/boring.notch/pull/1250), [1261](https://github.com/TheBoredTeam/boring.notch/pull/1261)
- [@legojrp](https://github.com/legojrp): [489](https://github.com/TheBoredTeam/boring.notch/pull/489)
- [@LouisVct](https://github.com/LouisVct): [1737](https://github.com/TheBoredTeam/boring.notch/pull/1737)
- [@LucaClrk](https://github.com/LucaClrk): [1734](https://github.com/TheBoredTeam/boring.notch/pull/1734)
- [@lucas-wyd](https://github.com/lucas-wyd): [1438](https://github.com/TheBoredTeam/boring.notch/pull/1438), [1472](https://github.com/TheBoredTeam/boring.notch/pull/1472)
- [@ludovickjankowski-web](https://github.com/ludovickjankowski-web): [1667](https://github.com/TheBoredTeam/boring.notch/pull/1667), [1668](https://github.com/TheBoredTeam/boring.notch/pull/1668), [1669](https://github.com/TheBoredTeam/boring.notch/pull/1669), [1671](https://github.com/TheBoredTeam/boring.notch/pull/1671), [1672](https://github.com/TheBoredTeam/boring.notch/pull/1672)
- [@LZWcc](https://github.com/LZWcc): [937](https://github.com/TheBoredTeam/boring.notch/pull/937)
- [@maybeabhinav](https://github.com/maybeabhinav): [1136](https://github.com/TheBoredTeam/boring.notch/pull/1136)
- [@Milanpatel35](https://github.com/Milanpatel35): [1550](https://github.com/TheBoredTeam/boring.notch/pull/1550), [1551](https://github.com/TheBoredTeam/boring.notch/pull/1551), [1552](https://github.com/TheBoredTeam/boring.notch/pull/1552), [1553](https://github.com/TheBoredTeam/boring.notch/pull/1553)
- [@mitzCanCode](https://github.com/mitzCanCode): [977](https://github.com/TheBoredTeam/boring.notch/pull/977)
- [@mkobra1](https://github.com/mkobra1): [1781](https://github.com/TheBoredTeam/boring.notch/pull/1781)
- [@morriisan](https://github.com/morriisan): [1422](https://github.com/TheBoredTeam/boring.notch/pull/1422)
- [@MPIT0T](https://github.com/MPIT0T): [1789](https://github.com/TheBoredTeam/boring.notch/pull/1789)
- [@munimx](https://github.com/munimx): [1396](https://github.com/TheBoredTeam/boring.notch/pull/1396)
- [@N39r19](https://github.com/N39r19): [1657](https://github.com/TheBoredTeam/boring.notch/pull/1657)
- [@nahel-b](https://github.com/nahel-b): [1109](https://github.com/TheBoredTeam/boring.notch/pull/1109)
- [@NicomUA](https://github.com/NicomUA): [1810](https://github.com/TheBoredTeam/boring.notch/pull/1810)
- [@OdysseasKalaitsidis](https://github.com/OdysseasKalaitsidis): [1409](https://github.com/TheBoredTeam/boring.notch/pull/1409)
- [@Paarth2006](https://github.com/Paarth2006): [1831](https://github.com/TheBoredTeam/boring.notch/pull/1831), [1833](https://github.com/TheBoredTeam/boring.notch/pull/1833)
- [@pandorTanmay-crypto](https://github.com/pandorTanmay-crypto): [1767](https://github.com/TheBoredTeam/boring.notch/pull/1767)
- [@pcanelas](https://github.com/pcanelas): [939](https://github.com/TheBoredTeam/boring.notch/pull/939)
- [@pcruiher08](https://github.com/pcruiher08): [1467](https://github.com/TheBoredTeam/boring.notch/pull/1467)
- [@PeshangALO](https://github.com/PeshangALO): [1382](https://github.com/TheBoredTeam/boring.notch/pull/1382)
- [@pierceluu10](https://github.com/pierceluu10): [1776](https://github.com/TheBoredTeam/boring.notch/pull/1776)
- [@pr28416](https://github.com/pr28416): [1047](https://github.com/TheBoredTeam/boring.notch/pull/1047)
- [@Pratyush038](https://github.com/Pratyush038): [1792](https://github.com/TheBoredTeam/boring.notch/pull/1792)
- [@Prognosticate-X](https://github.com/Prognosticate-X): [1832](https://github.com/TheBoredTeam/boring.notch/pull/1832)
- [@projectsofnavin](https://github.com/projectsofnavin): [1838](https://github.com/TheBoredTeam/boring.notch/pull/1838)
- [@q499439909](https://github.com/q499439909): [1853](https://github.com/TheBoredTeam/boring.notch/pull/1853)
- [@rajuptvs](https://github.com/rajuptvs): [1050](https://github.com/TheBoredTeam/boring.notch/pull/1050)
- [@Ramez-Ibrahim](https://github.com/Ramez-Ibrahim): [1854](https://github.com/TheBoredTeam/boring.notch/pull/1854), [1858](https://github.com/TheBoredTeam/boring.notch/pull/1858), [1859](https://github.com/TheBoredTeam/boring.notch/pull/1859), [1861](https://github.com/TheBoredTeam/boring.notch/pull/1861), [1862](https://github.com/TheBoredTeam/boring.notch/pull/1862), [1863](https://github.com/TheBoredTeam/boring.notch/pull/1863)
- [@rantoniuk](https://github.com/rantoniuk): [1288](https://github.com/TheBoredTeam/boring.notch/pull/1288), [1292](https://github.com/TheBoredTeam/boring.notch/pull/1292)
- [@ricardoyang00](https://github.com/ricardoyang00): [1371](https://github.com/TheBoredTeam/boring.notch/pull/1371)
- [@RiccardoSterchele](https://github.com/RiccardoSterchele): [1130](https://github.com/TheBoredTeam/boring.notch/pull/1130)
- [@RKBoss6](https://github.com/RKBoss6): [1369](https://github.com/TheBoredTeam/boring.notch/pull/1369)
- [@rodrigofdzr](https://github.com/rodrigofdzr): [1402](https://github.com/TheBoredTeam/boring.notch/pull/1402)
- [@Sanjeetkushwaha11111](https://github.com/Sanjeetkushwaha11111): [798](https://github.com/TheBoredTeam/boring.notch/pull/798)
- [@senolmurat](https://github.com/senolmurat): [854](https://github.com/TheBoredTeam/boring.notch/pull/854)
- [@ShehanCes](https://github.com/ShehanCes): [1097](https://github.com/TheBoredTeam/boring.notch/pull/1097), [1172](https://github.com/TheBoredTeam/boring.notch/pull/1172), [1632](https://github.com/TheBoredTeam/boring.notch/pull/1632), [1633](https://github.com/TheBoredTeam/boring.notch/pull/1633)
- [@sidharthsangelia](https://github.com/sidharthsangelia): [1388](https://github.com/TheBoredTeam/boring.notch/pull/1388)
- [@SkuraSshly](https://github.com/SkuraSshly): [1848](https://github.com/TheBoredTeam/boring.notch/pull/1848), [1849](https://github.com/TheBoredTeam/boring.notch/pull/1849)
- [@slinclau](https://github.com/slinclau): [1379](https://github.com/TheBoredTeam/boring.notch/pull/1379)
- [@SmritiReddyy](https://github.com/SmritiReddyy): [1795](https://github.com/TheBoredTeam/boring.notch/pull/1795)
- [@SpaceCypher](https://github.com/SpaceCypher): [1403](https://github.com/TheBoredTeam/boring.notch/pull/1403)
- [@squaked](https://github.com/squaked): [1314](https://github.com/TheBoredTeam/boring.notch/pull/1314)
- [@srihas115](https://github.com/srihas115): [1840](https://github.com/TheBoredTeam/boring.notch/pull/1840), [1841](https://github.com/TheBoredTeam/boring.notch/pull/1841), [1842](https://github.com/TheBoredTeam/boring.notch/pull/1842), [1843](https://github.com/TheBoredTeam/boring.notch/pull/1843), [1844](https://github.com/TheBoredTeam/boring.notch/pull/1844), [1845](https://github.com/TheBoredTeam/boring.notch/pull/1845), [1846](https://github.com/TheBoredTeam/boring.notch/pull/1846)
- [@swagdotsh](https://github.com/swagdotsh): [1702](https://github.com/TheBoredTeam/boring.notch/pull/1702)
- [@SwastikTripathi](https://github.com/SwastikTripathi): [1750](https://github.com/TheBoredTeam/boring.notch/pull/1750)
- [@Syed-Huzaifa](https://github.com/Syed-Huzaifa): [1329](https://github.com/TheBoredTeam/boring.notch/pull/1329)
- [@tabspacecoder](https://github.com/tabspacecoder): [1347](https://github.com/TheBoredTeam/boring.notch/pull/1347)
- [@taylorreid775](https://github.com/taylorreid775): [1634](https://github.com/TheBoredTeam/boring.notch/pull/1634)
- [@TemujinCalidius](https://github.com/TemujinCalidius): [1346](https://github.com/TheBoredTeam/boring.notch/pull/1346)
- [@TheBestVivBoy](https://github.com/TheBestVivBoy): [1303](https://github.com/TheBoredTeam/boring.notch/pull/1303), [1305](https://github.com/TheBoredTeam/boring.notch/pull/1305)
- [@theboringhumane](https://github.com/theboringhumane): [1609](https://github.com/TheBoredTeam/boring.notch/pull/1609), [1611](https://github.com/TheBoredTeam/boring.notch/pull/1611), [1612](https://github.com/TheBoredTeam/boring.notch/pull/1612), [1639](https://github.com/TheBoredTeam/boring.notch/pull/1639), [1640](https://github.com/TheBoredTeam/boring.notch/pull/1640), [1641](https://github.com/TheBoredTeam/boring.notch/pull/1641), [1642](https://github.com/TheBoredTeam/boring.notch/pull/1642), [1643](https://github.com/TheBoredTeam/boring.notch/pull/1643), [1644](https://github.com/TheBoredTeam/boring.notch/pull/1644), [1645](https://github.com/TheBoredTeam/boring.notch/pull/1645), [1646](https://github.com/TheBoredTeam/boring.notch/pull/1646), [1647](https://github.com/TheBoredTeam/boring.notch/pull/1647), [1648](https://github.com/TheBoredTeam/boring.notch/pull/1648), [1649](https://github.com/TheBoredTeam/boring.notch/pull/1649), [1650](https://github.com/TheBoredTeam/boring.notch/pull/1650), [1651](https://github.com/TheBoredTeam/boring.notch/pull/1651), [1652](https://github.com/TheBoredTeam/boring.notch/pull/1652), [1653](https://github.com/TheBoredTeam/boring.notch/pull/1653), [1765](https://github.com/TheBoredTeam/boring.notch/pull/1765)
- [@thehugapp](https://github.com/thehugapp): [1283](https://github.com/TheBoredTeam/boring.notch/pull/1283)
- [@Torus211](https://github.com/Torus211): [1754](https://github.com/TheBoredTeam/boring.notch/pull/1754), [1757](https://github.com/TheBoredTeam/boring.notch/pull/1757)
- [@VincentBurke](https://github.com/VincentBurke): [1038](https://github.com/TheBoredTeam/boring.notch/pull/1038)
- [@WGlegola](https://github.com/WGlegola): [1362](https://github.com/TheBoredTeam/boring.notch/pull/1362), [1366](https://github.com/TheBoredTeam/boring.notch/pull/1366)
- [@Yoorz-Truely](https://github.com/Yoorz-Truely): [1267](https://github.com/TheBoredTeam/boring.notch/pull/1267)
- [@ywrnpwvp89-dev](https://github.com/ywrnpwvp89-dev): [1724](https://github.com/TheBoredTeam/boring.notch/pull/1724)
