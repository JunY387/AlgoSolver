# Contributing

`main` should always build. Every change goes through a pull request.

## Workflow

1. Update `main` and create a branch:

   ```sh
   git switch main
   git pull
   git switch -c fix/short-description
   ```

   Prefixes: `feature/`, `fix/`, `docs/`.
2. Keep one topic per branch, and add or update a test when behaviour changes.
3. Run `./Scripts/test.sh`. For changes to windows, the prompt, providers or capture, also run
   `./Scripts/check-ui.sh`. For changes to the iPhone app or `Sources/Shared`, run `./Scripts/check-phone.sh`.
   The tests leave out the entry file `Relay.swift`, so run `./Scripts/build.sh` too. A type named like one in SwiftUI breaks only there.
4. Push and open a pull request:

   ```sh
   git push -u origin fix/short-description
   ```

5. The other person reviews it. Merge with **Squash and merge** once CI passes, then delete the branch.
   Pull requests that only change Markdown files do not run CI.

Say which files you are working on before you start a large change. `Workspace.swift` and
`GlassPrompt.swift` are big and touch most features, so two branches there will conflict.

## Working from Windows

You can edit any file, but only a Mac can compile or run the app. Open a draft pull request early and
let CI build it. `python Tests/DeckTest.py` works on Windows, and `Resources/Practice.html` opens in
any browser. If a change affects what the user sees or hears, ask someone with a Mac to try it
before merging, because CI does not run the app's windows or audio.

Add a new shell script with `git add --chmod=+x path/to/script.sh`, or it will not run on a Mac.

## Code

- Swift 5 mode, Apple frameworks only. Discuss a new dependency in the pull request before adding it.
- Code, comments, commit messages and pull requests are in English. Text shown in the app is in Chinese.
- Commit subjects start with a verb: `Fix question split across two pauses`.
- What counts as a question is decided in `Engine.swift` and `Dialogue.swift`, which prepared answer fits in
  `Matching.swift`, and remarks about the answer on screen in `Angle.swift`. When you fix a missed or false
  match, add that sentence to `Tests/MatchingCases.swift`, next to a similar one that must not match.
  When in doubt, leave a question to the model. A wrong answer on screen is worse than one that comes a second later.

## Never commit

- API keys. They belong in the keychain, through the app's preferences.
- Resumes, personal libraries, transcripts, or recordings and screenshots of real people. Tests use invented data.
- Your Apple team ID. Xcode writes `DEVELOPMENT_TEAM` into `RelayPhone.xcodeproj` when you choose a team, so leave
  that change out of commits.
- `Scripts/local.env`, `Scripts/phone.local.xcconfig` or anything under `dist/` and `.build/`.

If a key is ever pushed, revoke it in the provider's console right away. Deleting the commit is not enough.

## API cost

Tests use mock responses. Before running `./Scripts/effort-bench.sh` without `--dry-run`, set
`--budget` and use your own key.
