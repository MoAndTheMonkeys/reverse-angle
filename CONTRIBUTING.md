# Working on Reverse Angle

## Set up

You need an Apple silicon Mac with Xcode 26.6 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen), Rust with the `aarch64-apple-ios` target, FFmpeg, Node 24 and Python 3.11 or later with NumPy and Pillow. On Linux you can run everything except the Swift app.

```sh
python3 tools/rehearsal.py     # makes the 24-second practice film the app and its tests use
python3 check.py               # the whole check; on a Mac with the practice film it includes the app's tests
```

`check.py` is the one command that proves a change, and CI runs it too. Without the practice film it skips the Swift tests, so make the film first.

## Build the app

```sh
cd native && bash build.sh
```

It runs the tests, draws the icon, builds the Mac app and has the app check its own package. The Mac app lands in `native/build/Build/Products/Release/Reverse Angle.app`, signed for your Mac only.

To give that app to someone else, run `bash native/package.sh`. It removes your folder names from the app, checks it again and writes a zip to `native/build/download`.

The iPad app is compiled unsigned. Set `TEAM_ID` to your own Apple team to sign it for a device. Apple ties a bundle identifier to one team, so change `com.moandthemonkeys.reverseangle` in [project.yml](native/project.yml) for your own build.

Useful ways to open the app:

| Argument | What it does |
|---|---|
| `--film <path or name>` | Chooses the film, by full path or by its name in the app's Documents folder |
| `--diagnostic` | Makes the run a diagnostic test once the viewer agrees to eye tracking |
| `--developer`, `--viewer` | Turns the developer version on or off for this device. It opens on its own page, where Begin records you with the choices you made last time. A guest still gets their own page, with every choice off |
| `--reveal <session id>` | Opens the [reveal](docs/glossary.md) of a past run in the developer version |
| `--verify-package` | Checks the packaged app without opening a window |

None of them turns on a camera or a recording: the viewer still makes each choice by hand.

## Rules

- **No real people.** Never commit or attach a recording, a session, a key or a real person's results. Tests and pictures use invented viewers.
- **Run `python3 tools/check_public.py` before you push.** It looks for private paths, addresses and files that must stay out.
- **Say only what was measured.** What the app could not measure is unknown, never zero.
- **One change at a time,** with a test that failed before it. Show before and after in the pull request.

## Which test covers what

`bash native/test.sh` compiles every test program and runs it in a temporary home folder. To run some of them: `REVERSE_ONLY="AudienceChecks.swift ScreenChecks.swift" bash native/test.sh`.

| Question | Harnesses |
|---|---|
| Are calibration and uncertainty rules preserved? | Checks, DriftChecks |
| Do provisional points stay private across all results? | DeliveryChecks, AudienceChecks |
| Does the head placement ask for the right movement, does the gold head wait for a viewer who falls behind, does every light sound once, do poses pause the film without blocking it, and does the reveal page hold the whole run? | PlacementChecks. The page’s own verdict rules are tested by `node --test tests/reveal.test.mjs`. |
| Does the whole head survive a session, and do the saved head, eyes and screen lead back to the light the viewer looked at? | HeadChecks |
| Does single-session review work with and without a movie? | ReviewChecks, FlowChecks |
| Does the film clock survive a pause or interruption? | FlowChecks, LifecycleChecks |
| Does the previous run survive a new run and a failed write? | StoreChecks, MediaChecks |
| Does a finished session survive a quit or kill during the save, and does a long session leave the main thread free? | SafetyChecks |
| Does the recorder last a whole film? | [soak.sh](native/soak/soak.sh). It records generated picture and sound for the minutes you give, then seals and reopens the session. Build `lib/` once with test.sh, then run `bash soak/soak.sh <empty folder> 120`. It needs about 4 GB for two hours and is not part of the suite. |
| Can a recorded cue and its audio be located after reopening? | ResearchReplayChecks, RelinkChecks, EndToEndChecks |
| Does analysis respect consent and missing landmarks? | ObservationChecks |
| Do enrollment, encrypted delivery, expiry and aggregation behave correctly? | EnrollmentChecks, DeliveryChecks, AudienceChecks |
| Does the studio’s storage survive a kill, a full disk, a damaged file and a withdrawal, and does its window stay responsive? | StorageChecks. It kills a copy of itself at each storage step. |
| Do shared moments beat chance, and do lost faces stay out of the counts? | ReactionChecks. Set `REVERSE_REACTION_FILMS=200` to print false-alarm and detection rates over many invented audiences instead of running the checks. |
| Do two cuts seen by different people differ at a moment beyond chance, and is missing footage kept apart from no movement? | CutChangeChecks. Set `REVERSE_CUT_FILMS=1000` to print false-alarm and detection rates instead, with `REVERSE_CUT_LENGTHS` and `REVERSE_CUT_CASES=0/4` to run a part. |
| Do operator choices agree with startup, including relaunch? | OperatorChecks |
| Are the film's cuts found, and are scene figures averaged per viewer? | ShotChecks. Set `REVERSE_SHOT_FILM` to a film made by repeating the sample film to measure speed, memory and accuracy. |
| Does each note reach an editing app on the right frame, with its text intact? | MarkerChecks |
| Does the saved PDF report hold the right counts, stills and notes, lay out cleanly, carry no codes or paths, and leave the window free while it is made? Does it say what changed between two cuts? | ReportChecks. Set `REVERSE_REPORT_PARTS="layout sample"` to run some of its parts. [StudioReport](native/StudioReport.swift) decides what the report says and [ScreeningReport](native/ScreeningReport.swift) draws it. |
| Do play, frame steps, shuttle and stops land on the exact frame, and do keys stay out of text fields? | TransportChecks. FirstUseChecks presses the keys in an offscreen studio window. |
| Does the studio keep notes, ranges, drafts, scene edits and playback stops, and does the timeline zoom to the right place? | StudioChecks |
| Are study, cut and site names confirmed only by the device's own words? | NameChecks |
| Does the sample study leave the real catalog alone, and do the first steps, import reasons and filters hold? | FirstUseChecks |
| Do messages stand side by side, and does the list of past imports survive reopening, damage and a file that cannot be written, without naming a withdrawn session? | ImportChecks |
| Do the counted and left-out groups add up to every imported session, do empty results say why, does a receipt code lead to a withdrawal, and does each failed session tell the operator what to do? | BasisChecks |
| Do the real screens render with a full audience? | ScreenChecks. Set `REVERSE_SHOTS` to an absolute folder to keep the pictures. |

## Where things live

| Question | Source owner |
|---|---|
| How does the app start and switch roles? | [Launch](native/Launch.swift), [App](native/App.swift), [Operator](native/Operator.swift) |
| Where is the logo drawn, and which colour means what? | [Logo](native/Logo.swift). It repeats the outlines of [Icon.svg](native/Icon.svg), and `verify.py` checks that they match. Coral marks what to press and what is chosen; gold marks what was measured and what needs care. |
| What is recorded and when? | [Camera](native/Camera.swift), [the head, the screen and the lights](native/HeadFrame.swift), [MediaRecorder](native/MediaRecorder.swift), [FrameRoom](native/FrameRoom.swift) |
| How is the head placed, and what sounds? | [Placement](native/Placement.swift), [its screen](native/PlacementView.swift), [Chime](native/Chime.swift) |
| How is a run with known answers scored and shown? | [EyeTest](native/EyeTest.swift) scores it and writes the page, [reveal.html](native/reveal.html) holds the verdict rules and the screen, [RevealView](native/RevealView.swift) opens it in the app. [test_film.py](tools/test_film.py) makes the films, their sounds and their keys. |
| What survives a failed check? | [Model](native/Model.swift), [SessionStore](native/SessionStore.swift), [Rust analysis](native/analysis.rs), [bridge](native/Bridge.h) |
| What does a local reviewer see? | [Review model](native/Review.swift), [Private review](native/ReviewView.swift), [ResearchReplay](native/ResearchReplay.swift), [ObservationAnalysis](native/ObservationAnalysis.swift), [ObservationView](native/ObservationView.swift) |
| How is the master divided into shots and scenes? | [Shots](native/Shots.swift), [StudioScenes](native/StudioScenes.swift) |
| Which records may cross devices? | [Enrollment](native/Enrollment.swift), [PairingView](native/PairingView.swift), [Delivery](native/Delivery.swift) |
| Which frame and timecode does a moment have, and how does it reach the edit? | [Timecode](native/Timecode.swift), [marker writers](native/MarkerExport.swift), [export menu](native/MarkerExportView.swift), [notes panel](native/StudioNotes.swift) |
| How is a different master reviewed? | [Relink](native/Relink.swift), [Audience catalog](native/AudienceCatalog.swift), [its storage](native/AudienceLibrary.swift), [summary](native/AudienceSummary.swift), [who is counted](native/AudienceBasis.swift) and [its panel](native/StudioBasis.swift), [shared moments](native/Reactions.swift), [changes between cuts](native/CutChanges.swift), [notes](native/AudienceNotes.swift), [Studio model](native/Studio.swift), [Studio screens](native/StudioView.swift), [first use and sample](native/StudioFirstUse.swift), [past imports](native/StudioImports.swift), [naming](native/StudioNaming.swift) |
| How do the playhead and the keyboard work? | [Transport](native/Transport.swift) owns frames, shuttle, stops and which key does what. [TransportView](native/TransportView.swift) listens in the window. |

[SampleStudy](native/SampleStudy.swift) generates a 208-second film, 48 synthetic viewers across two cuts and three sites, and one private report. Every person and reaction in it is invented. ScreenChecks renders the app’s views offscreen from it and opens no window. The hardware video surface stays black in those pictures.

The studio keeps everything the team edits in one small `catalog.json`. Beside it, `catalog.audience/` holds one file per accepted session and one per distinct sound fingerprint. A new Codable field on `AudienceCatalog` is saved in the small file without further work. An older single-file catalog moves over once, on first opening. To calculate another result for the studio screens, add a field to `StudioReview`: it is calculated off the main thread with the others. A test that reads a result first calls `await studio.settled()`.

[Reactions](native/Reactions.swift) lists the seconds where more viewers changed mouth position, or turned their heads, than their own usual rates explain. It shifts every viewer to random times 999 times and keeps a second when its score passes 97.5% of the shuffled films' highest scores, separately for each movement. Together that is about one false film in 20. For a master of L seconds it leaves out the first min(120, L/10), needs min(600, half of what remains) measured seconds from a viewer, shifts by at least min(60, a quarter of what remains) and compares each viewer with their own rate over ±min(300, L/7) seconds. Films under 120 seconds are refused. A fixed ±300 seconds on a short film turned a steady drift into false moments: 12.9% of no-effect films at 208 seconds with 120 viewers, against 5.4% with the scaled window (1,000 films each). With the shipped rules, 1,000 invented no-effect audiences per case gave 4.4% to 6.5% across 5 to 120 viewers and 208 to 7,200 seconds. An audience that all grows restless near the end shows as a moment: 12% of two-hour films and 60% of 208-second films. Real movement patterns are untested.

[CutChanges](native/CutChanges.swift) compares two cuts seen by different people. Rows are the moments either cut's own shared-moment test lists. At a row's peak second it takes each viewer's usual rate out of both groups and measures the gap in extra movement. It then deals the viewers into two random groups 999 times, lists moments again in each deal and keeps the largest gap. A row is changed when at most 5% of deals reach its gap anywhere. Relisting matters: calling a moment changed because it stands out in one cut only was wrong in 68% to 99% of no-change comparisons. Thresholds for random groups come from random groups. Without that, 10 viewers against 60 on cameras that see four times the movement gave 13.6% false changes over two hours. The gap leaves out viewers already mid-movement, who cannot show a new one. The counts on screen keep them.

With 1,000 invented no-change comparisons per case, 5 to 60 viewers per cut, equal and unequal groups, gaps and unlike cameras, 3.6% to 6.8% named a change, at 208 and 7,200 seconds. A noise in one room of three raises that to 20% to 29%. Changes found over 7,200 seconds: 69% of 100% against 0% with 5 and 5 viewers, 84% of 80% against 20% with 20 and 28, 50% of 60% against 20% with 30 and 30, 20% of 40% against 20% with 60 and 60. A participant code that appears in both audiences stops the movement comparison. Real audiences are untested. To simulate on a shared Mac, set `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` for one thread per process.

## Licence

Reverse Angle is under the [GNU Affero General Public License, version 3](LICENSE). A contribution comes under the same licence.

The app uses Apple's frameworks and contains Rust's standard library with the packages it brings. Their notices are in [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt), and `package.sh` puts a copy in the app. A new Rust version can bring other packages, so check that file when you change it. There is no other outside code, and its sample film and sounds are made by the code in this repository.
