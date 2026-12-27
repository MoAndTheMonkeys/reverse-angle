# Reverse Angle

Read [CONTRIBUTING.md](CONTRIBUTING.md) for the build, the checks and the rules, and [docs/glossary.md](docs/glossary.md) for the words the app uses.

- Test through the public interface, and give each rule one owner. The session model decides whether eye tracking is usable, so the replay, the export and the studio always agree.
- Keep face visibility, eye tracking and movement apart. Never infer attention or emotion from them. Mark what was not measured as unknown.
- After a change to saving or recovery, check that a second session leaves the first readable and that an interruption leaves recoverable data.
- Never commit a recording, a session, a key or a real person's results. Tests use invented viewers.
