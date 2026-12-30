<h1>
<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="docs/images/logo-dark.svg">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/logo-light.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark-animated.svg">
  <img src="docs/images/logo-light-animated.svg" alt="Reverse Angle: a camera with one eye, above three people of its audience" width="520">
</picture>
</h1>

**See what the screen saw.**

Show your unfinished film to a small audience. Then see, moment by moment, where they moved together, and take your notes to the edit.

Open source. It runs on your own Mac: no server, no account.

[Download for Mac](https://github.com/MoAndTheMonkeys/reverse-angle/releases/latest) · [Build it](CONTRIBUTING.md) · [Run a screening](docs/operator.md) · [Full details](docs/DETAILS.md)

https://github.com/user-attachments/assets/84acb95c-9262-43a4-b38a-88aed5cba456

> **Early version.** It has not been tested with a real audience. Start with the sample study and its 48 invented viewers.
>
> **Opening it the first time.** Your Mac blocks the app, because it has no paid Apple certificate.
> 1. Unzip it and move Reverse Angle to Applications.
> 2. Open it. On the warning, click **Done**, not Move to Trash.
> 3. Go to System Settings, Privacy & Security, and click **Open Anyway**. Confirm once more.

## Highlights

- **Find the moments they shared.** The studio lists where more viewers moved together than chance explains, and plays those moments in a row.
- **Compare two cuts.** Show each cut to a different audience. See what changed, what was cut out, and where the evidence is not enough.
- **Take notes to your edit.** Markers for Resolve, Avid, Premiere and Final Cut, plus a PDF report.
- **Viewers choose.** Camera, microphone, analysis and sharing are separate choices, and all can be off.
- **Recordings stay put.** The studio receives encrypted results, never the film or a viewer's video.
- **Gaps stay gaps.** When the app could not measure something, it says so.

![The studio timeline of the sample film: gold marks show where the invented audience's mouths and heads moved together](docs/images/timeline.png)

| The moments they shared | The viewer decides |
|---|---|
| ![A list of three moments in the sample film, such as "28 of 28 changed mouth position" at the joke](docs/images/moments.png) | ![The viewer's choices, all off at the start: eye tracking, video, analysis, voice and sending results](docs/images/choices.png) |

*The film and its viewers are invented.*

## Good to know

- It shows what people did, not what they felt.
- [Eye tracking is unproven.](docs/DETAILS.md#eye-tracking) Do not base a cut on it.
- The marker files have not been opened in the editing apps yet. An outside reader, OpenTimelineIO, finds the right names and times in the Premiere file and the right times in the Resolve file. Check the first marker by eye.
- You need an Apple silicon Mac with macOS 14 or later. The iPad app needs your own Apple signing.

Music in the video: ["Happy Beats & Business Moves Vol. 1"](https://ende.app/en/song/12866-happy-beats-business-moves-vol-1) by Sascha Ende, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), shortened.

Made by MO and The Monkeys. [Security and privacy](SECURITY.md)

Copyright (c) 2026 Mo Hilaly. [AGPL-3.0](LICENSE): use it, change it, share it. Share a changed version, and you publish your changes under the same licence.
