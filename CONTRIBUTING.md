# Contributing to NotificationQueue

## Branch strategy

Start from the branch you want to merge into. Keep each pull request focused on one change.

| Work | Start from | Open the PR against |
| --- | --- | --- |
| Compatible feature, fix, documentation or maintenance | `main` | `main` |
| Work for a major release in progress | `version/<major>` | The same version branch |
| Final review of a major release | The completed `version/<major>` branch | `main` |
| Trying published changes together | [`dev`](#testing-with-dev) | No PR needed |

Name short-lived branches `feat/<description>`, `fix/<description>`, `docs/<description>` or `chore/<description>`. Use lowercase words separated by hyphens.

```bash
git switch main
git pull --ff-only
git switch -c fix/coverage-warning-timing
```

Use a draft PR for unfinished work. GitHub requires a PR to merge into `main`, with zero approving reviews required. Both `main` and `dev` are protected against deletion and force pushes.

## Testing with dev

Point a test app at [the `dev` branch](README.md#installation) to try several changes together. Keep release dependencies on a version tag.

[Sync dev](https://github.com/Aeastr/NotificationQueue/actions/workflows/sync-dev.yml) merges `main` first, then the other published branches in this repository in name order. It runs on pushes outside `dev`, checks twice an hour for older branches missing the workflow and can be run manually from Actions.

The workflow pushes once after all merges succeed. If a merge conflicts, the published `dev` stays at its previous revision. Check the failed run for the branch and files. Resolve the conflict on a local copy of `dev`, push the resolution without forcing and rerun **Sync dev**. Deleting a branch leaves its merged changes in `dev`. Revert those changes explicitly to remove them.

## Pull requests

Open `Package.swift` in Xcode to work on the library. The manifest uses Swift tools 5.10. See [platform support](Sources/NotificationQueue/Documentation.docc/Integration/PlatformSupport.md) for deployment targets.

- Describe the change and any impact on existing apps, saved journals or pending reminders. Include migration steps for breaking changes.
- Run `swift test` on macOS for scheduling or storage changes. Use the test stores and clock to cover overflow, failures and retries.
- Check the demo app when a change affects app integration. Update the relevant [DocC guide](Sources/NotificationQueue/Documentation.docc/NotificationQueue.md) and examples when usage changes.
- Record the checks you ran, their results and any remaining gaps. The package workflow builds and tests Swift changes in PRs to `main` and `version/<major>`.

Use a short title such as `fix(scheduling): preserve warning time after a refill`. Mark breaking changes with `!` before the colon and explain the migration in the PR.

## Major releases and snapshots

Create a temporary branch such as `version/2` from `main` when several changes need to be tested together for a major release. Base that release’s work on `version/2` and merge its PRs there. Continue shipping compatible updates from `main` and port relevant fixes to the active version branch in separate PRs.

After each PR merges into a version branch, [Version Snapshot](https://github.com/Aeastr/NotificationQueue/actions/workflows/pre-release.yml) publishes a prerelease for the merged commit and comments on the PR with a SwiftPM dependency. Use that revision to reproduce a particular test build. Snapshot tags follow `version-<major>-YYYYMMDD-HHMMSS-<sha>` in UTC.

When the major release is ready, open a PR from the version branch to `main`. Retire the version branch after the release.

## Choosing a release version

Compare the changes since the last stable tag. Use the largest applicable bump.

| Change | Example starting from `1.0.0` |
| --- | --- |
| Existing apps must change code, migrate stored data or raise their deployment target | Major · `2.0.0` |
| A new capability works with existing apps unchanged | Minor · `1.1.0` |
| A fix restores expected behaviour | Patch · `1.0.1` |

Validate the merged commit on `main`, tag it with the chosen version and write [release notes](https://github.com/Aeastr/NotificationQueue/releases) covering changes and upgrade steps. Keep published tags in place. Ship corrections through a new PR and a new version.
