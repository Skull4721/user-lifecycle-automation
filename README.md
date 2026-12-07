# User Lifecycle Automation (PowerShell + Active Directory)

[![CI](https://github.com/Skull4721/user-lifecycle-automation/actions/workflows/ci.yml/badge.svg)](https://github.com/Skull4721/user-lifecycle-automation/actions/workflows/ci.yml)

Automates the account work every IT team does by hand: **new hires, role changes and departures**, straight from the HR spreadsheet. Accounts get created in the right place with the right groups, people who change jobs get exactly the access the new job needs, and people who leave are locked out the same day, with a report of everything that changed.

Built as a PowerShell module with safety first: **every change can be previewed with `-WhatIf`, running the same file twice changes nothing, and privileged groups are never touched automatically.**

## Why this matters

Manual onboarding and offboarding is slow and error-prone. New hires wait days for access, people keep permissions from old jobs, and former employees sometimes keep working accounts, a common way breaches start. This tool turns HR's daily export into consistent, auditable directory changes.

## What it does

| HR row | What happens |
|---|---|
| **Hire** | Creates the account with a unique username (`jgarcia`, then `jgarcia2` on a collision), in the department's OU, with the department and title groups, the manager set, and a random temporary password that must be changed at first logon. Future start dates create the account **disabled**, and the run on the start date enables it. Hire rows for former employees re-enable and update their old account. |
| **Change** | Moves the account to the new department's OU, updates title and manager, adds the groups the new role needs and removes the ones it doesn't. **Only groups listed in the config are touched**: access an admin granted by hand stays. |
| **Terminate** | Disables the account **first** (so if anything later fails, they're already locked out), resets the password to a random value nobody knows, writes the date, ticket and former groups into the description, removes group memberships, and moves the account to the Disabled OU. Membership in **Domain Admins** or another protected group is flagged for a human instead. |
| **Cleanup** | `Remove-ExpiredUser` deletes offboarded accounts after the retention period (30 days by default), and only when it can prove the account is old enough. |

### Safety features

- **Preview everything:** `-WhatIf` shows each change without making it, and `-Confirm` asks one change at a time.
- **Idempotent:** accounts are matched on `employeeID`, not name, so rerunning a file is safe.
- **Bad input never gets half-applied.** Every row is validated: required fields, date format, known departments, and a ticket number on terminations. A duplicated employee ID rejects every copy, because guessing could disable the wrong person.
- **Failures are contained.** If a step fails for one person, their remaining steps stop, so nobody ends up half-configured, and everyone else is still processed.
- **Privileged groups are off-limits.** The config is refused if it would let automation grant Domain Admins, Enterprise Admins and the like.
- **No secrets in output.** Temporary passwords only ever exist as `SecureString`s and never appear in output, logs or reports.
- **Names handled properly:** accents and punctuation are handled (José García → `jgarcia`, Siobhan O'Brien → `sobrien`), the 20-character `sAMAccountName` limit is respected even with a number added, and two new hires with the same name in one file get different usernames.

## How it works

```mermaid
flowchart LR
    CSV[HR export CSV] --> I[Import-HrFeed<br/>validate every row]
    CFG[lifecycle.config.json<br/>OUs, group rules,<br/>protected groups] --> P
    I -->|valid rows| P[Get-LifecyclePlan<br/>decide every change,<br/>change nothing]
    I -->|rejected rows| R
    P --> X[Invoke-LifecyclePlan<br/>-WhatIf / -Confirm]
    X --> D{Directory}
    D --> AD[(Active Directory<br/>New-ADDirectory)]
    D --> MEM[(In-memory demo<br/>New-MemoryDirectory)]
    X --> R[Export-LifecycleReport<br/>HTML + CSV]
```

**Plan, then apply.** All the decisions happen in `Get-LifecyclePlan`, which only reads. `Invoke-LifecyclePlan` executes the plan through a small "directory" interface. In production that's Active Directory, and in tests and demo mode it's an in-memory directory with the same behavior. That's why the whole tool can be tested, and tried, on any machine without a domain.

```
UserLifecycle/        the module (Public = commands, Private = helpers)
config/               OU paths and group rules
samples/hr-feed.csv   a realistic HR file, including bad rows on purpose
scripts/              Invoke-UserLifecycle.ps1 (run everything), Initialize-LabDirectory.ps1
tests/                Pester 5 tests
docs/lab-setup.md     build a free AD lab at home
```

## Try it in 2 minutes (no Active Directory needed)

In PowerShell 7 or Windows PowerShell 5.1:

```powershell
git clone https://github.com/Skull4721/user-lifecycle-automation
cd user-lifecycle-automation
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath .\samples\hr-feed.csv -Demo -WhatIf   # preview
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath .\samples\hr-feed.csv -Demo           # run
```

Then open the HTML report in `reports\`. (If Windows blocks the script, run `Set-ExecutionPolicy -Scope Process Bypass` first.)

The sample file is built to show every behavior:
- four hires, including two people named Smith on the same day and a hire who starts in the future
- a promotion and a department move
- a departure where the person is a Domain Admin
- a departure scheduled for later
- four broken rows

The run exits with code `2`, meaning "done, but some things need a person": the rejected rows and the Domain Admin review.

## Use it on a real (lab) domain

See **[docs/lab-setup.md](docs/lab-setup.md)** to build a free Windows Server lab, create the OUs and groups with `Initialize-LabDirectory.ps1`, and run the feed against real Active Directory. That guide also covers running it on a schedule with a least-privilege service account.

```powershell
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath \\fileserver\hr\today.csv -WhatIf
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath \\fileserver\hr\today.csv
Remove-ExpiredUser -Config (Get-LifecycleConfig .\config\lifecycle.config.json) -Directory (New-ADDirectory -UpnSuffix corp.lab) -WhatIf
```

| Exit code | Meaning |
|---|---|
| 0 | Everything applied (or previewed) cleanly |
| 1 | At least one change failed |
| 2 | No failures, but rows were rejected or something needs manual review |

## Tests

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser
Invoke-Pester ./tests -Output Detailed
```

The Pester suite covers:
- username edge cases (accents, collisions within a run, length limits)
- password strength
- config safety
- CSV validation
- every hire, change and termination path
- idempotency
- `-WhatIf` making no changes
- failure isolation
- HTML encoding in reports
- retention-based cleanup
- an end-to-end run of the demo script

GitHub Actions runs PSScriptAnalyzer (warnings fail the build) and the Pester suite on **Windows and Ubuntu**, then performs a demo run and uploads its report as a build artifact.

## Tech stack

| Area | Tools |
|---|---|
| Language | PowerShell 5.1 and 7 |
| Directory | Active Directory (ActiveDirectory module), with a no-AD demo mode |
| Input | HR feed CSV, JSON config |
| Quality | Pester tests with coverage, PSScriptAnalyzer |
| CI | GitHub Actions on Windows and Linux |

## What CI checks

Every push and pull request runs [GitHub Actions](.github/workflows/ci.yml):

- **Lint + Pester (windows-latest / ubuntu-latest)**: PSScriptAnalyzer (errors and warnings fail the build); Pester tests with code coverage; Demo run of the sample HR file (no Active Directory needed); Upload demo report

## Design decisions

- **Plan/apply split:** the same reason Terraform shows a plan before it applies. Reviewing changes before they happen is the safest way to automate identity.
- **Match on employeeID, never on name:** names change and collide, and HR's ID doesn't.
- **Disable before anything else on termination:** the most important step happens first.
- **The description field as an offboarding record:** it's present in every AD schema (unlike Exchange's extension attributes), so cleanup can prove when someone left.
- **Compatible with Windows PowerShell 5.1 and PowerShell 7:** the ActiveDirectory module is most at home on 5.1, so the code avoids 7-only syntax.

## Limitations

- New hires' temporary passwords are set but not delivered. In a real company that goes through a secure channel (the manager collects it in person, or a self-service password reset enrollment), which is outside this tool.
- It manages on-premises Active Directory. Microsoft Entra ID (cloud) accounts would need a Microsoft Graph directory implementation, which the directory interface is designed to allow.
- Group rules are department- and title-based. Anything finer-grained (project access, shared mailboxes) still needs a request and approval process.

## Ideas for later

- A Microsoft Graph directory for Entra ID / Microsoft 365, including license assignment
- Mailbox handling on departure (convert to shared, forward to the manager)
- Automatically open a help desk ticket for every "needs manual review" item
- Send the run report by email or post it to Teams

## License

MIT. See [LICENSE](LICENSE).
