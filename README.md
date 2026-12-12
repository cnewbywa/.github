# Technology test project

This is a technology test project: one social and team posting app, built twice to compare technologies.

| Variant | Repository | Under test |
|---|---|---|
| Micronaut | [micronaut-platform](https://github.com/cnewbywa/micronaut-platform) | Micronaut 5, Maven, PostgreSQL, Kafka, ClickHouse |
| Spring Boot | [spring-platform](https://github.com/cnewbywa/spring-platform) | Spring Boot 4, Gradle, MongoDB, Pulsar, Pinot |

Both use Java 25, GraalVM native images, Keycloak, OpenFGA, React, Go and Kubernetes.

Shared repositories: [frontend](https://github.com/cnewbywa/frontend), [media-workers](https://github.com/cnewbywa/media-workers),
[contracts](https://github.com/cnewbywa/contracts), [system-tests](https://github.com/cnewbywa/system-tests), [deploy](https://github.com/cnewbywa/deploy),
[identity](https://github.com/cnewbywa/identity), [infra-aws](https://github.com/cnewbywa/infra-aws), [ai-skills](https://github.com/cnewbywa/ai-skills). This repository holds the shared
Taskfiles, setup script, Git hooks, reusable workflows, templates and the ruleset script.

Plans: [platform-plans](https://github.com/cnewbywa/platform-plans/blob/main/docs/plans/README.md).

## Set up a machine

The reference setup is Ubuntu on WSL 3.0, but the script checks tools and versions, not the
distro. It runs on Linux, macOS and Windows and installs system packages with whichever of `apt`,
`dnf`, `yum`, `zypper`, `pacman`, Homebrew or `winget` it finds; the WSL-specific steps are
skipped elsewhere. Alpine (musl) is not supported.

macOS and Windows are best effort: CI runs on Linux only and neither has been tried on a real
machine. On Windows, run it and the `task` commands in Git Bash (from Git for Windows). Native images are not set up there,
and on Windows on ARM kind and Tilt are left to you. On every system, install Node, Go, Docker, the
GitHub CLI and Java yourself: the script checks them and says what is missing.

```bash
./scripts/setup.sh
```

## AI tools are optional

Nothing needs an AI tool. Claude Code is installed only on request: `task setup -- --with-claude`,
or `AI_TOOLS=claude` in a `.env` file next to `scripts/setup.sh` (gitignored, a per-machine
setting, separate from the running stack's own `.env`). Each repository's `AGENTS.md` holds the
tool-neutral instructions; its `CLAUDE.md` imports it and adds the Claude-only parts.

## AI review on pull requests

Advisory only: never a required check, and nothing else depends on it. When a pull request from one
of the repository's own branches is opened or marked ready for review (not drafts, not forks, not
Renovate or Dependabot), the review team from `ai-skills` runs and posts the must-fix and should-fix
findings as one comment. Add the `ai-review` label to run it on demand, on a draft too, or again
after changes. A comment containing `@claude`
from someone with write access gets a read-only answer.

It needs a `CLAUDE_CODE_OAUTH_TOKEN` secret in each repository, from `claude setup-token`; without
one the jobs say so and do nothing. The token uses your Claude subscription's limits.

## Use from another repository

- `Taskfile.yml`: include `../.github/taskfiles/common.yml` (plus `maven.yml` and `stack.yml` as needed) with `flatten: true`.
- `lefthook.yml`: `extends: [../.github/lefthook/common.yml]`.
- Workflows: `uses: cnewbywa/.github/.github/workflows/<name>.yml@main`.
- `system-tests.yml`: a pull request job of an app repository (`build: services` or `build: frontend`). It builds the
  pull request's images, starts the stack of `deploy` with them (everything else is the latest published image) and runs
  the smoke set of `system-tests`. A change that must land together with a change in `system-tests` or `deploy`
  fails until that one is merged (the clones of `deploy`, `identity` and `system-tests` follow `main`, on purpose).
  Call it from a `pull_request` trigger, never `pull_request_target`.

Keep this clone next to the others, in a folder named `.github`.

## Maven downloads in CI

Third-party libraries come from Maven Central, not from a mirror: downloaded libraries are not verified
against checksums or signatures of our own, so each extra host would be trusted blindly. Maven
Central limits downloads per address, so the test and native jobs reuse their cache across POM
changes within a month. Each month's first run downloads everything once: starting from last
month's cache would carry old and bad files forward for good.

The image builds that are published start from that cache too (`container-publish.yml` restores it and hands it to
the build as `maven-cache`; it never saves it), so they fetch only what is missing. What goes into an image from there
is what a job of the default branch downloaded earlier. A download that fails and may work later is tried again
(`scripts/mvn-retry.sh`).

A repository gets 10 GB of Actions cache, and the oldest entries are evicted beyond that. Trivy saves its database, a
gigabyte, every day, and merged pull requests leave their caches behind, so a repository with large caches calls
`cache-cleanup.yml` daily (`scripts/clean-actions-cache.sh`; with `--dry-run` it only lists). The calling job must grant
`actions: write` and `pull-requests: read`; the workflow's header shows a caller.

## Container images

`docker/` holds the shared templates. Runtime bases are pinned by digest and must be ones Trivy can
scan. Native images are compiled on Debian 13 and run on distroless `cc`. Every image has a health
check; as distroless has no tools, a service handles `--healthcheck` itself.

## Licence

[Apache License 2.0](LICENSE)
