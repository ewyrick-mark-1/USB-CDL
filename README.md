# USB-CDL
Full SoC USB interface, made in SystemVerilog
## Overview

source: source files \
testbench: tb files \
waves: saved wavefiles

Core files hold dependencies and other sv file parameters

## Setup on ececomp
See 'OPTIONAL - Syncing with ececomp' below for automated syncing with repo. 

> [!IMPORTANT]
> For this project, we use the same MG username. To set this up, go to ece337 directory level Makefile & change the MG variable to "team4". This is the same username all modules in the project use. After changing this, run ```make veryclean``` and ```make buildsys_setup``` from the ece337 directory.  
>
> When adding a module, use the included ```make module_% SUB_DIR=cdl``` command. Run this command from the ece337 directory. This command automatically automatically initializes the source, testbench, and core file for you.
>
> More details on piazza post

## Github workflow

Make a branch for your work. Periodically merge pull main and merge. Make sure main **always compiles** and runs fine before pushing to remote, so others dont spend time debugging your issue. 

Branches are ideally made per module, but this is not required.

## OPTIONAL - Syncing with ececomp

Pushing to remote from ececomp isn't allowed, so your personal computer sits in the middle. ececomp acts as a second git remote that your personal computer pulls from and pushes to over SSH. 

```
GitHub (origin)  <-->  your personal computer  <-->  ececomp (ececomp)
```

Replace these placeholders in the commands below:

| Placeholder | Meaning | Example |
|---|---|---|
| `<branch>` | the branch you're working on | `usb-ahb` |
| `<host>` | your SSH host alias for ececomp (from `~/.ssh/config`) | `mgaccount-remote` |
| `<cdl-path>` | absolute path of your CDL folder on ececomp | `/home/ecegridfs/a/<user>/ece337/cdl` |

### One-time setup

**1. personal computer: clone the repo and check out your branch**
```bash
git clone git@github.com:ewyrick-mark-1/USB-CDL.git
cd USB-CDL
git checkout <branch>
```

**2. personal computer (only if ececomp already has CDL files): copy them in and commit**
```bash
rsync -av <host>:<cdl-path>/ ./
git add -A && git commit -m "Import CDL files from ececomp" && git push origin <branch>
```

**3. ececomp: set the old folder aside and make an empty repo**
```bash
mv <cdl-path> <cdl-path>.bak    # skip if the folder doesn't exist yet
mkdir -p <cdl-path> && cd <cdl-path>
git init -b <branch>
git config receive.denyCurrentBranch updateInstead
git config user.name "Your Name"
git config user.email "you@example.com"
```
- Use the same name and email as your GitHub account so your ececomp commits are credited to you.
- Leaving out `--global` keeps these settings in this repo only.
- Git won't fill a folder that already has files in it, which is why the old one is set aside.

**4. personal computer: add ececomp as a remote and push**
```bash
git remote add ececomp <host>:<cdl-path>
git push ececomp <branch>
```

**5. ececomp: check nothing was lost, then remove the backup**
```bash
diff -r <cdl-path>.bak <cdl-path> -x .git && rm -rf <cdl-path>.bak
```
The backup is deleted only if the folders match. Repo files that weren't in the old folder (such as `LICENSE` and `README.md`) show up as extra files, which is expected.

### Daily use

**Work done on ececomp → GitHub**
1. ececomp: `git add -A && git commit -m "..."`
2. personal computer: `git pull ececomp <branch>`, then `git push origin <branch>`
3. personal computer: `git push ececomp <branch>`, so ececomp gets any merge commit from step 2

**Teammates' work on GitHub → ececomp**
1. ececomp: commit or discard any edits first. Git refuses the push while ececomp has uncommitted changes, which protects them.
2. personal computer: `git pull origin <branch>`, then `git push ececomp <branch>`

**Switching branches:** check out the branch on your personal computer, then `git push ececomp <branch>`. Then on ececomp, run `git checkout <branch>`. A push only updates ececomp's files when it goes to the branch ececomp has checked out.

## Testbenches

Run from the ece337 directory: `make vlint_<module>`, `make qsim_<module>_src` (RTL), `make qsim_<module>_syn` (synthesized netlist), `make qsimgui_<module>_src` (waves). Each self-checking TB prints PASS/FAIL per test and a summary line.

| Module | TB | Tests |
| --- | --- | --- |
| usb | tb_usb | 10 (H2E, E2H, malformed, wrong address, loopback) |
| usb_rx | tb_usb_rx | 24 |
| usb_tx | tb_usb_tx | 14 |
| usb_data_buffer | tb_usb_data_buffer | 14 |
| usb_ahb_subordinate | tb_usb_ahb_subordinate | uses the course AHB model |

### usb_ahb_subordinate
<img width="1758" height="887" alt="image" src="https://github.com/user-attachments/assets/0192d976-350f-424b-ad34-989aba5c384c" />

