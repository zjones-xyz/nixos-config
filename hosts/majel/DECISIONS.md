# majel — decision log

The Home Assistant host: a Lenovo IdeaCentre 310S replacing the Raspberry Pi 5.
Each entry: **decision → alternatives → rationale.**

**Documentation only.** There is no `configuration.nix` yet. `PLAN.md` is the
onboarding plan, and its §9 lists the decisions still open. Each one gets an
entry here once it is made.

Dates are UTC.

---

## 1. The name

**`majel`** (2026-11-09). *Alternatives:* `zora`, `holly`, `mother`, `edi`,
`wiener`, `tardis`, `rocinante`, `lcars`, `zen`, `orac`, `eddie`, `gideon`,
`munin`, `hugin`, `falken`, `morgan`, `nemo`.

*Why `majel`:* Majel Barrett voiced the Starfleet computer for decades. Hers is
the voice that answered "Computer, lights", which is this host's whole job. It
also ties to the fleet's existing Star Trek name, memory-alpha, the way pegasus
and galactica pair up from Battlestar Galactica.

*Rejected along the way:*

- **Ace Combat's `zoe`.** It is the owner's own name, which makes
  `ssh zoe@zoe` ambiguous.
- **`dision`.** It is named after the Ace Combat 3 antagonist who wanted to
  upload everyone into the Electrosphere. Not a namesake for the box that runs
  the house.
- **Battlestar Galactica and Firefly** have no ship's AI to borrow from.
  Galactica survived because its computers were *not* networked.

---

## 2. Role: the fleet's canary first, Home Assistant later

**majel joins the fleet as the canary host, not yet as the Home Assistant
host, and runs without root encryption until something stateful lands on
it** (2026-12-25). *Alternatives:* onboard it as planned with Home Assistant
and PLAN.md §4's option B (TPM2 unlock); onboard it as the canary but with
the fleet default unlock (option A).

*Why defer Home Assistant:* the owner is delaying the port. The refactoring
plan (`docs/REFACTOR-PLAN.md`, #246) wants a host that holds nothing
stateful, takes every shared module first, runs any deploy automation first,
and can be reimaged without loss. majel is that host for as long as Home
Assistant stays off it. Home Assistant remains the last piece of software to
migrate into the fleet (#246 decision 4), and which host it lands on is
decided then.

*Why option D now:* §4 rejected "no root encryption" because it failed one
of #141's two stated goals, the protection of Home Assistant's tokens and
occupancy history. With nothing of that kind on the box, the goal does not
apply yet, and a canary that an agent session deploys to without the owner
in the loop has to come back from a reboot on its own, kernel and initrd
changes included. Option B would also do that, but it adds TPM enrolment to
the first install for a host that is going to be reimaged more than once.

*Consequences accepted:*

- majel's sops age key (its SSH host key) sits on plain disk, so its secrets
  file carries only what majel itself needs and never a fleet-wide value.
- An agent session reaches it by pushing a `testing-majel` branch that comin
  applies (#246 W24), since a cloud session has no route to the LAN;
  deploy-rs (#246 W25) is for a session that runs on pegasus or serenity.
- §4's question is answered for now, not closed: when Home Assistant or any
  other stateful service is scheduled for majel, it is reinstalled with
  option B, and that reinstall is the moment to re-read §4.
