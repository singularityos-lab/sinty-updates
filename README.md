# sinty-updates

Signed update feed for Sinty OS, served at `updates.sinty.dev`. `updated` polls the
manifest, verifies `root -> signing-cert -> manifest`, and pulls artifacts from the matching
GitHub Release through the restricted streaming proxy. Signatures are the trust, not the
host; private keys never live here.

## Publish

```
PRODUCT_VERSION=26 PRODUCT_BUILD=26A011 \
AMD_FIRMWARE_VERITY_HASH=<hash> NVIDIA_FIRMWARE_VERITY_HASH=<hash> \
  ./publish.sh <version> <rootfs.erofs> <kernelcache.efi>
```

Keep `firmware-active-{amd,nvidia}.{img,hash}` in the same directory as
`<rootfs.erofs>`. Then upload the eight listed artifacts to the `<version>` GitHub
Release and push.

## Changelogs

`changelogs/<version>.json` says what changed in each release, and
[sinty.dev/builds](https://sinty.dev/builds/) shows it. The publish workflow writes the file
from `release/changelog.json` of the OS repository and stops if it is missing or was already
used. `desktop` lists the releases of Sinty Desktop that the build brings: their changes are in
the [`releases`](https://github.com/singularityos-lab/singularity-desktop/tree/master/releases)
folder of its repository.

## Artifact proxy

The Worker route at `/artifacts/<version>/<asset>` follows the GitHub Release redirect on
behalf of clients that require a direct `200` response. It accepts only the fixed OTA asset
names and streams response bodies without buffering them.

With a `GITHUB_TOKEN` secret set, the Worker resolves assets through the authenticated
GitHub API instead of anonymous downloads. A fine-grained token with read-only access to
public repositories and no extra permissions is enough:

```
wrangler secret put GITHUB_TOKEN
wrangler deploy
```

```
node --test test/worker.test.mjs
wrangler deploy --dry-run
```

## Use of Generative AI

Maintainers may use generative AI tools as assistants while working on sinty-updates. Non-trivial assisted commits disclose the tool, model, and scope of the work.

AI tools may assist with code comments, documentation, repetitive code, and issue triage. Maintainers make project decisions and review every assisted change before it is merged.

Use these trailers for non-trivial assisted commits:

```plain
Assisted-by: <tool>:<model-version>
AI-Scope: <what the tool generated and the prompt or a short prompt summary>
```

Single-line completions, renames, and formatting changes do not need trailers.

Coding agents must also follow [AGENTS.md](AGENTS.md) before changing files,
creating commits, or opening pull requests.
