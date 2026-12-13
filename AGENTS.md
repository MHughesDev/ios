# Orbit Mobile session handoff

See [START_HERE.md](START_HERE.md) for the first session and six assignment prompts.

Read the [accepted architecture decisions](DECISIONS.md) before changing shared boundaries. They govern implementation direction.


Start by reading [Vision](VISION.md), [Roadmap](ROADMAP.md), [Architecture](ARCHITECTURE.md), [Integration](INTEGRATION.md), [Design](DESIGN.md), [Compatibility](COMPATIBILITY.md) and [Testing](TESTING.md). Use [Tasks](TASKS.md) to select the first open, unclaimed issue. The first lead assignment is [Separate workspace style from installed runtime](https://github.com/MHughesDev/ios/issues/2). Verify the current issue status before acting. These documents describe future goals as well as shipped behavior.

Own mobile profiles, touch interactions, the native device picker and Simulator lifecycle. Mac owns shared rendering, storage, build tools and host discovery. Treat the mac submodule as read-only. Request upstream changes by issue and adopt reviewed commits in pin PRs.

1. Inspect the checkout, uncommitted changes, current main, issue activity and open PRs. Preserve user work. Use a dedicated worktree if the checkout is occupied. Initialize the pinned dependency with git submodule update --init. Never develop inside the submodule.
2. Work on a feature branch per issue. Define the expected user outcome and a failing test or reproduction. Keep independent lanes in separate worktrees. The session lead handles shared file conflicts and final integration. Use only available parallel capacity.
3. Keep public code independent of private products. No private source, account data, credentials, Apple assets or OS images. Preserve saved profile IDs. Keep browser storage local. Do not change host settings, buy infrastructure or install runtimes on someone’s behalf.
4. Run the README checks and review the rendered workspace. Document observed results, blocked tests, compatibility changes and rollback. Update docs when contracts change. Never claim native functionality from a mock.
5. Submit all work through PRs with linked issues. Never push directly to main or force-push. Merge your own work after review, required approvals and green applicable checks. Resolve failures without disabling checks. Verify main and the resulting commit. Leave a blocked PR open with the specific reason.
6. Deploy only by manual dispatch after merge and explicit release instruction. No PR deployment. End the session with merged work, outstanding blockers and next issue links. Never silently close unfinished issues.
