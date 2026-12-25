# GitHub

Glide's code can be sent to a private repository named `Glide` in the owner's own account. It happens only when the owner asks. There is no hook, timer or watcher, and the app itself never goes online.

**Why there are two histories.** The full history stays on this Mac, because older commits hold home folder paths, pictures and a personal address. GitHub gets a clean copy with its own history from the folder `Glide GitHub Copy` next to this project. Don't edit that folder.

**What goes** is listed in `Scripts/sync.json`: source, tests, tools and a few documents. Screenshots, reports, briefs, releases, layouts, archives, keys and anything that looks private never go.

## First time

Sign in once, in Terminal. Your browser opens for it, and the sign-in is kept by GitHub's own tool.

```bash
brew install gh && gh auth login --hostname github.com --git-protocol https --web
```

Then:

```bash
python3 -I Scripts/sync.py --connect
```

It makes the private repository, tests the exact files, sends one commit to `main` and checks that it arrived.

## Later

See what would be sent, then send it:

```bash
python3 -I Scripts/sync.py
```

```bash
python3 -I Scripts/sync.py --push "What changed" Sources/GlideUI/Panel.swift
```

The first only looks. The second commits the files you name, tests that commit and sends it. Name a deleted file after `--delete`.

It stops, and sends nothing, if the account, address or branch isn't the expected one, the repository is public, GitHub has something this Mac doesn't, anything unrelated is staged, a file looks private, a test fails, or the project changes meanwhile. It never overwrites, merges, or sends tags.

## Disconnect

This keeps both copies and the repository, and only cuts the connection:

```bash
git -C "../Glide GitHub Copy" remote remove origin
```

`gh auth logout` also forgets the sign-in on this Mac.
