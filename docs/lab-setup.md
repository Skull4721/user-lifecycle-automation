# Build a free Active Directory lab at home

This gives you a real domain to run the tool against, using free evaluation software. It takes about an hour, most of it waiting for installs.

## What you need

- A PC with 16 GB RAM (8 GB works if you close other apps) and about 60 GB of free disk space.
- A hypervisor:
  - **Windows 10/11 Pro, Enterprise or Education:** Hyper-V is built in. Turn it on in *Settings → System → Optional features → More Windows features → Hyper-V*, then restart.
  - **Windows Home:** Hyper-V isn't available. Use **Oracle VirtualBox** (free) instead; the steps are the same idea.
- **Windows Server evaluation** ISO (free for 180 days) from the Microsoft Evaluation Center. Pick the newest Windows Server with Desktop Experience.

## 1. Create the server VM

1. New VM: 2 CPUs, 4 GB RAM, 60 GB disk, attached to the ISO.
2. Install *Windows Server (Desktop Experience)*. Set a strong local Administrator password.
3. Rename the server and give it a fixed IP (in PowerShell as Administrator):

   ```powershell
   Rename-Computer -NewName DC01 -Restart
   ```

## 2. Make it a domain controller

```powershell
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
Install-ADDSForest -DomainName corp.lab -DomainNetbiosName CORP -InstallDns
```

It asks for a recovery (DSRM) password, then restarts. Sign in as `CORP\Administrator`.

`corp.lab` matches `config/lifecycle.config.json`. If you choose another domain name, update the `DC=` parts and `UpnSuffix` in the config.

## 3. Create the OUs and groups

Copy this repo onto the server (or a domain-joined PC with RSAT), then:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\Initialize-LabDirectory.ps1 -WhatIf   # preview
.\scripts\Initialize-LabDirectory.ps1           # create
```

Open **Active Directory Users and Computers** (`dsa.msc`) to see `Corp → Users → Front Desk / Veterinary / Billing / IT`, `Corp → Disabled Users` and `Corp → Groups`.

## 4. Run the HR feed

```powershell
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath .\samples\hr-feed.csv -WhatIf   # preview every change
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath .\samples\hr-feed.csv           # apply
```

The first time, the Change and Terminate rows will report errors, because those employees (E1001–E1005) don't exist in a brand-new lab. Create them with a "Hire" file first, or add them by hand with matching `employeeID` values. Then run it again and open the report in `reports\`.

## Managing AD from your own PC (optional)

On Windows 10/11 Pro, install the AD tools:

```powershell
Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
```

## Running it on a schedule (how a real company would)

- Use a **group Managed Service Account (gMSA)** or a dedicated service account, not Domain Admin.
- **Delegate only what it needs** on the `Corp` OU (Delegation of Control Wizard): create, disable, move and modify user objects, reset passwords, and modify membership of the groups listed in the config.
- A Task Scheduler job runs `Invoke-UserLifecycle.ps1` each morning after the HR export lands. Exit code `1` (a failure) or `2` (needs attention) triggers an email or a help desk ticket.
- Keep the HR export share readable only by HR and the service account.
