<div align="center">

<img src="web/public/logo.svg" width="84" alt="ARTEX logo" />

# ARTEX

**Autonomous penetration testing that keeps its receipts.**

Self-hosted, LLM-driven multi-agent offensive security. A planner explores, workers run real
tools, and every finding stays bound to the assets and HTTP traffic that prove it.

[![Release](https://img.shields.io/github/v/release/FreshPete/artex-dev?label=release&color=6b34db)](https://github.com/FreshPete/artex-dev/releases)
[![License](https://img.shields.io/github/license/FreshPete/artex-dev?color=6b34db)](LICENSE)
[![CI](https://github.com/FreshPete/artex-dev/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/FreshPete/artex-dev/actions/workflows/ci.yml)
[![Go](https://img.shields.io/github/go-mod/go-version/FreshPete/artex-dev?color=6b34db)](go.mod)

[Quick start](#quick-start) · [How it works](#how-it-works) · [What's in this fork](#whats-in-this-fork) · [Installation](#installation) · [Configuration](#configuration) · [Security](SECURITY.md)

</div>

---

## What ARTEX is

ARTEX is not a chat wrapper around a scanner. A planner splits a goal into intents, workers
execute them with real tools, and the results are written back into **two linked graphs**: one
for what's known about the target, one for how the test is progressing. Every finding can carry
the captured request and response that justify it, and every autonomous action passes through
scope rules, approval gates and budgets.

- **It explores, it doesn't chat.** Goal decomposition, intent dispatch, worker execution and
  write-back form a closed loop that keeps advancing until the goal is proven.
- **Two graphs, one audit trail.** The shared asset graph says *what exists*; the per-task
  exploration graph says *what was tried, what it produced, and why*. Anchors link the two.
- **Findings with evidence.** A recording MITM proxy and a browser extension capture real
  traffic; findings, evidence quotes and retests are tied to the exact request/response.
- **Autonomy with brakes.** Human-in-the-loop approvals, argv-prefix rules, scope/deny gates,
  token and turn budgets, a target noise governor, and prompt-injection framing on tool output.

## What's in this fork

This checkout continues from [Autumn-27/artex](https://github.com/Autumn-27), an AGPL-3.0 project
whose original repository is no longer public (see [License and disclaimer](#license-and-disclaimer)
for the attribution this project is required to carry forward). On top of that base, this fork
adds:

- **A much larger skills library.** Skills are the trigger-loaded knowledge files that tell
  planner/worker agents how to approach a given technique. This fork grew the set from the
  original's narrower web/API-focused catalog to roughly 50 directories spanning external and
  internal recon, Active Directory attacks, Windows/Linux privilege escalation, exploit
  development and reverse engineering, bug-bounty-platform APIs, OSINT tooling, and general
  pentest-lab/tooling reference — aimed at full-spectrum engagements rather than just web/API
  surfaces.
- **Deeper default attack-chain ambition in the planner.** The built-in planner prompt now treats
  AD/domain attack-chain techniques (Kerberoasting, AS-REP roasting, delegation abuse, ADCS
  misconfiguration abuse, NTLM relay, attack-path reasoning toward a privileged target) as
  first-class exploration directions, on the same footing as a web/API exploit chain — still
  bounded by whatever operation constraints a task declares.
- **Explicit, narrow autonomy limits alongside that expansion.** Two boundaries were added
  deliberately, not as an afterthought: a direction that would disable or blind the target's own
  security tooling gets *recorded* (as a finding or fact) rather than auto-dispatched — it only
  becomes actionable once an operator names that exact action in a goal or hint. Developing
  custom malware/implants or performing anti-forensics (log clearing, timestomping, trace-wiping)
  is excluded from autonomous intent generation entirely, with no carve-out even if a task's goal
  text seems to call for it.
- **A pass to make the skill content trustworthy, not just present.** Skill files absorbed from a
  separate internal catalog carried a mix of accurate technique knowledge and, in a few cases,
  guessed-and-wrong tool descriptions or host-specific operational instructions that don't apply
  outside their original environment. Content here has been reviewed with that distinction in
  mind rather than bulk-trusted.
- **Scrubbed for public, environment-agnostic sharing.** This checkout has had every
  organization-specific identifier (real tenant/subscription IDs, internal hostnames and IP
  ranges, personnel handles, internal codenames) replaced with placeholders, so it can be read and
  run without leaking details about wherever it was last deployed.

None of this changes the core architecture described below — same planner/worker loop, same two
graphs, same evidence-bound findings.

## How it works

1. **A task gets a goal.** Goal text names an explicit target (host/URL/IP/path) plus whatever
   else is in scope.
2. **The planner reads the situation and emits intents.** Each intent is a one-sentence
   exploration direction with enough target/asset binding to dedupe against what's already
   running or done.
3. **Workers execute one intent each**, using the skills library and real tools (HTTP, Bash,
   recorded traffic), then write facts/findings back into the graph and stop.
4. **The planner judges goals** against what's been proven, and keeps dispatching new directions
   until the goal is met or every reasonable route is exhausted.
5. **Findings carry evidence.** A finding closes a goal only when it has verifiable grounding —
   a bound traffic reference for HTTP-class findings, or an observed tool-output fact otherwise.

## Quick start

```bash
git clone https://github.com/anonartex/artex.git
cd artex
cp .env.example .env            # set POSTGRES_PASSWORD (and optionally an LLM key)
docker compose up -d --build    # builds from this checkout, starts PostgreSQL
```

Open **http://localhost:8787**. On the first visit `/setup` asks for the one-time setup token
printed at startup:

```bash
docker compose logs artex | grep "Setup token"
```

## Installation

### One-click install script

```bash
git clone https://github.com/anonartex/artex.git
cd artex
./install.sh
```

The script detects or installs Docker, then offers **① all-Docker** (writes `.env`, runs
`docker compose up -d --build`) or **② local build and run** (generates `config.json`, builds the
embedded binary, starts it).

The UI listens on `127.0.0.1` by default. To reach it from another machine (or from Windows when
ARTEX runs inside WSL), set `ARTEX_BIND_ADDR=0.0.0.0` in `.env` (the setup token still protects the
first-run claim), or keep loopback and use a reverse proxy or SSH tunnel.

### Docker Compose directly

```bash
git clone https://github.com/anonartex/artex.git
cd artex
cp .env.example .env            # set POSTGRES_PASSWORD, optionally ANTHROPIC_API_KEY
docker compose up -d --build
# -> http://localhost:8787
```

This builds the image locally from the checkout (`docker compose build` after any change to
`skills/` — the skills directory is baked into the image at build time, not bind-mounted, so
editing it on disk has no effect until you rebuild). Requires the Docker **buildx** plugin
(BuildKit); Docker Desktop and get.docker.com include it.

## Configuration

Copy `.env.example` to `.env` and set at minimum `POSTGRES_PASSWORD`. Everything else can be left
for first-run setup in the UI, or set directly:

- `ARTEX_BIND_ADDR` — `127.0.0.1` (default, host-local) or `0.0.0.0` to reach the UI from another
  machine.
- `ARTEX_TRUSTED_PROXIES` — comma-separated CIDRs whose `X-Forwarded-For` the login rate limiter
  trusts, if you're behind a reverse proxy.
- `ARTEX_SECRET_KEY` — optional key for secrets encrypted in the database; leave empty to
  auto-generate at `keys/secret.key` on first start (only set this explicitly when `./keys` isn't
  persistent across restarts).
- `ANTHROPIC_API_KEY` / `OPENAI_API_KEY`, or `ARTEX_LLM_PROVIDER` / `ARTEX_LLM_MODEL` /
  `ARTEX_LLM_BASE_URL` / `ARTEX_LLM_PROXY` — LLM provider wiring; any OpenAI-compatible or
  Anthropic-compatible endpoint works, including a local Ollama reachable at
  `host.docker.internal:11434`.

Per-engagement controls (company/asset scope, target-gate exemptions, token/turn budgets, noise
profile) are configured through the UI per task — see [How it works](#how-it-works) above for what
they bound.

## Security

See [SECURITY.md](SECURITY.md) for the vulnerability reporting channel. ARTEX is an offensive
tool that executes real commands and real HTTP requests against whatever it's pointed at — read
[License and disclaimer](#license-and-disclaimer) before running it against anything you don't
own outright.

## References and prior art

- [Cairn](https://github.com/oritera/Cairn)
- Approval-details UI inspired by [AegisHook](https://github.com/RuoJi6/AegisHook)

---

## License and disclaimer

### Open source license

This project continues from [Autumn-27/artex](https://github.com/Autumn-27), licensed under the
**GNU Affero General Public License v3.0 (AGPL-3.0)**; see the [LICENSE](LICENSE) file for the
full terms. This fork is distributed under the same license, and that attribution is carried
forward regardless of who is currently maintaining a given checkout — the original repository is
no longer public, so the link above points to the author's profile.

Anyone may use, modify and distribute this project, but **derivative works must also be
open-sourced under AGPL-3.0**; in particular, **if you modify this project and provide it to
users over a network (for example as an online service), you must make the corresponding complete
source code available to those users**.

> **Important**: the open source license does not restrict how the software is used. The usage
> restrictions and disclaimer below are additional terms from the maintainers.

**ARTEX is an offensive-security tool. Use it only against systems you own, or that you are
explicitly authorized to test (your own lab, your organization's assets, or a bug bounty /
vulnerability disclosure program's targets within its published scope and rules of engagement).
Any use without authorization violates these terms.**

### Permitted use

- Read, learn and study this project's source code;
- Run it against systems you own or in isolated lab environments;
- Run it against authorized bug bounty / vulnerability disclosure targets, within their published
  scope and rules of engagement;
- Academic research and code review.

### Prohibited actions

- Scanning, probing, exploiting or attacking any website, online service or networked system
  without the explicit authorization of its owner;
- Testing outside a program's published scope, or in violation of its rules of engagement;
- Illegal intrusion, data theft, extortion, denial of service, or any destructive or criminal
  activity;
- Any use that violates the laws and regulations of your country or region.

### Compliance responsibility

Users must comply with all laws and regulations of their country or region regarding
cybersecurity, data protection and computer crime. **All legal liability and consequences arising
from the use of this tool are borne by the user.**

### Disclaimer

This project is provided "as is", without any express or implied warranty. The authors and
contributors are not liable for any direct or indirect loss, data loss, system damage or legal
dispute caused by the use of this tool (whether used properly or not). **Downloading, installing
or using this project means you have read, understood and agreed to all of the above terms.**
