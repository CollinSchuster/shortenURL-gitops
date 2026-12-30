# shortenURL-gitops

A complete GitOps delivery pipeline that runs on one laptop at no cost. Code goes in one end. Out the other come signed, tested releases, and a production release that fails too many requests or gets too slow is rolled back automatically.

**GitOps** means that Git holds the description of what should be running, and a tool inside the cluster keeps making the cluster match it.

> **The app is a placeholder.** [shortenURL-app](https://github.com/CollinSchuster/shortenURL-app) is a deliberately small URL shortener. It gives the pipeline something real to build, test, release and break. The pipeline is the project, and you can [put your own app in it](#use-it-for-your-own-project).

## Start here

| Read this | When you want to |
|---|---|
| [Quick start](#quick-start) | Run the pipeline on your own computer |
| [Three-minute demo](docs/DEMO.md) | Watch a bad release get caught and rolled back |
| [Glossary](docs/GLOSSARY.md) | Look up any term. It explains each one as it is used in this project |
| [Use it for your own project](#use-it-for-your-own-project) | Replace the URL shortener with your app, and see what to be careful about |
| [Reliability target](docs/SLO.md) | See what counts as a "bad" release |
| [Decisions](docs/adr) | Find out why it was built this way, and what each choice costs |
| [How to clone](#how-to-clone-this-repo) | Get a copy, if you are new to Git |

## How it works

```mermaid
flowchart TB
  subgraph build ["BUILD: on GitHub"]
    direction LR
    dev(["Developer"]) -->|"1 push"| app["shortenURL-app<br/>app code"]
    app -->|"2 build"| ci["GitHub Actions<br/>test, scan, sign"]
    ci -->|"3 publish"| ghcr[("GHCR<br/>image storage")]
  end

  subgraph release ["RELEASE: the cluster pulls, nothing pushes into it"]
    direction LR
    kargo["Kargo<br/>finds new images"] -->|"5 commit"| gitops["shortenURL-gitops<br/>what should run"]
    gitops -->|"6 pull"| argo["Argo CD<br/>applies the change"]
  end

  subgraph run ["RUN: in the Kubernetes cluster on your computer"]
    direction LR
    kyverno{"Kyverno<br/>signed?"} -->|"8 yes"| envs["dev, staging, prod<br/>the running app"]
    envs -->|"9 measure"| prom["Prometheus<br/>request results"]
    prom --> rollouts["Argo Rollouts<br/>keep or undo"]
    rollouts -->|"10 decide"| envs
  end

  build -->|"4 new image found"| release
  release -->|"7 start new copies"| run

  classDef person fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:2px
  classDef git fill:#dbeafe,stroke:#1d4ed8,color:#0b1f4d,stroke-width:2px
  classDef deliver fill:#ede9fe,stroke:#6d28d9,color:#2e1065,stroke-width:2px
  classDef guard fill:#fee2e2,stroke:#b91c1c,color:#450a0a,stroke-width:2px
  classDef live fill:#dcfce7,stroke:#15803d,color:#052e16,stroke-width:2px
  classDef measure fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px
  class dev person
  class app,ci,ghcr,gitops git
  class kargo,argo deliver
  class kyverno guard
  class envs live
  class prom,rollouts measure
  style build fill:#f8fafc,stroke:#94a3b8,color:#0f172a
  style release fill:#f8fafc,stroke:#94a3b8,color:#0f172a
  style run fill:#f8fafc,stroke:#94a3b8,color:#0f172a
  linkStyle default stroke:#64748b,stroke-width:2px
```

*Blue is on GitHub. Purple moves releases along, red guards the door, green is your app, and yellow watches it.*

Follow the numbers:

1. **Build (1 to 3).** A push to the app repo starts GitHub Actions, which tests the code, scans it for known security holes, and publishes a signed image. An **image** is the app packaged with everything it needs to run.
2. **Release (4 to 6).** Kargo finds the new image and commits its version to this repo. Argo CD sees the commit and applies it.
3. **Run (7 to 10).** Kyverno checks the signature before anything starts. In prod, Prometheus measures how the new version treats real requests, and Argo Rollouts keeps it or rolls it back.

Kargo repeats steps 5 to 8 for each environment. dev comes first, then staging, each with its own test. prod waits for a person to approve it.

**Who can change the cluster?** No outside service holds a password or key to the Kubernetes cluster. GitHub and GitHub Actions cannot log in to it, so a hijacked build cannot deploy anything directly. The cluster reaches out instead:

| The cluster pulls | From | Using |
|---|---|---|
| What should be running | This repo on GitHub, about once a minute | Argo CD |
| The app's images | GitHub Container Registry (GHCR), `ghcr.io` | Kargo finds them, Kubernetes downloads them |

One credential goes the other way. Kargo holds a GitHub token, stored only in the cluster, that lets it commit to this one repo.

## Measured results

From 25 December 2026, on a 6-core Intel laptop with 8 GB of memory for Docker.

| What | Result |
|---|---|
| A change in Git reaches prod | 25 seconds after the push. Argo CD checks about once a minute, so it can take a little longer than that |
| A release that fails 20% of requests is caught and rolled back | 64 seconds after the push, with no one involved. 96 of 7,200 requests failed |
| Losing one copy of the app under load | 0 of 1,801 requests failed |
| Losing Redis (the app's storage) under load | 11 seconds of errors, no links lost |
| Image size | 84 MB, with no shell, and not running as root |

Two write-ups go with these numbers. They cover different kinds of failure:

- **Broken on purpose:** the [game day report](docs/gamedays/2026-12-25.md) covers four faults caused deliberately, to see how the system copes.
- **Broken by accident:** the [postmortem](docs/postmortems/2026-12-25-grafana-memory.md) covers an unplanned problem found during testing. The dashboard tool had slightly too little memory, which slowed the whole cluster. The postmortem records how it was traced and fixed.

## How it stays safe

### Only images we can vouch for may run

The app's image must carry a signature from our own build. Any other image, such as Redis, must be **pinned**: named by its exact fingerprint (`@sha256:...`) and not by a label such as `latest`.

**What could go wrong without this.** A label can be moved. Suppose an attacker takes over the account of a popular image's publisher and points `latest` at a copy that steals passwords. Nothing in your files changes, but the next time a pod restarts, your cluster downloads the attacker's copy and runs it beside your data. A fingerprint cannot be moved: if the contents change, so does the fingerprint.

Pinning proves that an image has not changed. It does not prove that the image was safe to begin with, so check an image before you pin it.

### Every version is tested where it runs

Kargo waits until every new copy of the app is running. It then uses the app like a visitor would for 30 seconds, and only lets the version move on if that goes well.

**The wait was added after a test passed for the wrong reason.** At first, Kargo tested as soon as Argo CD had applied a change. But "applied" only means that Kubernetes accepted it. On the first promotion to staging, the test started 17 seconds before any new copy was ready. It passed, partly by testing the *old* version.

**Why that matters in a company.** A test like that approves releases nobody has really tested. It stays green until the day a broken version reaches customers, and then the team is looking for a fault in a release that "passed". Waiting costs a few seconds per release and means a pass can be trusted. Details are in [decision 8](docs/adr/0008-wait-before-testing.md).

### A bad release stops itself

A new prod version first gets about half of the traffic. If fewer than 99.5% of its requests succeed, or it is too slow, the old version takes over again. The exact rules are in the [reliability target](docs/SLO.md).

### Everything gets the least access it needs

This is the **principle of least privilege**: each part can do its own job and nothing else. The aim is to limit the *blast radius*, which is how much an attacker or a mistake can reach from one broken part.

| Part | What it may do | So if it is compromised or wrong |
|---|---|---|
| The app | Talk to its own Redis, and look up names | An attacker inside it cannot reach the internet, the other environments or the Kubernetes API |
| A commit to this repo | Create only the kinds of resource the app needs | A malicious commit cannot give itself more permissions |
| Chaos experiments | Break things in staging | A mistyped experiment cannot take down prod |
| Kargo's GitHub token | Write to this one repo, until it expires | A leaked token does not open your other repos |

The trade-off is effort. Each new connection must be allowed on purpose, and a forgotten rule looks like a bug. That is worth it because you cannot predict which part will fail, but you can decide in advance how far the damage spreads.

### Nothing is reachable from outside

Every service is internal to the cluster. You open one with a **port-forward**: a temporary, private tunnel from your own computer to one service. It accepts connections only from your computer, and closes when you press Ctrl-C.

It is not the same as port forwarding on a home router, which opens a door for the internet. This opens nothing to anyone else.

## Known limits

This is a learning project on one computer. Use this table to judge what would have to change for yours.

| Limit | Fine for | Be careful if | What to change |
|---|---|---|---|
| **One node and one Redis per environment.** If either stops, that environment stops | Demos, learning, internal tools that can be down for a few minutes | People or other systems depend on it around the clock: payments, health, live chat, real-time data | At least three nodes in different zones, and a replicated or managed database |
| **All environments share one cluster.** A problem in dev can slow prod | One person or a small team | A test must never affect customers, or you have to prove they are separated | A separate cluster for prod |
| **The first step of a release is about half of the traffic,** because prod starts with two copies | A handful of users, or test traffic | You have many users. With 10,000 active, a bad release could reach about 5,000 before it is caught | More copies, or a service mesh, so that a release can start at 1% to 5% |
| **A quiet app cannot be judged.** With no traffic, a release pauses for a person | Apps in constant use, or demos with test traffic | Your app gets only a few requests a minute | Send test traffic during a release, or judge over a longer time |
| **Alerts are shown but not sent** | Someone is watching the screen | Anyone would mind an outage at 3 AM | Turn on Alertmanager and connect it to email, chat or a pager |
| **Kargo uses one person's GitHub token,** which expires | A personal project | More than one person relies on it. Releases stop when the token expires or that person leaves | A GitHub App owned by the organization |
| **No backups.** `make down` deletes the data, and a power cut can lose about the last second of links | Data you can recreate | You store anything you could not lose | Scheduled backups, and practise restoring them |
| **One shared admin sign-in** for each tool | One person | You need to know who did what, or remove one person's access | Single sign-on, with permissions for each group |

## Quick start

You need to know how to open a terminal and run a command. Everything else is explained here.

**You will need** a computer with 16 GB of memory, of which Docker gets 8 GB. It was built and tested on an Intel Mac. The Linux and Windows steps use the same scripts, but have not been tested on those systems yet.

### 1. Set up your system

<details>
<summary><b>macOS</b></summary>

1. Install [Docker Desktop](https://docs.docker.com/desktop/setup/install/mac-install/) and open it. In **Settings > Resources**, set memory to 8 GB.
2. Install Git and `make`:

   ```bash
   xcode-select --install
   ```

3. Install the four tools below. On an Apple silicon Mac, [Homebrew](https://brew.sh) is easiest:

   ```bash
   brew install kind kubernetes-cli helm kargo
   ```

   On an Intel Mac, use the script under **Install the tools without Homebrew**, further down.

</details>

<details>
<summary><b>Windows</b></summary>

The scripts are written for Linux and macOS, so on Windows they run inside **WSL**, which is Linux running within Windows.

1. In PowerShell, opened as administrator, install WSL with Ubuntu, then restart:

   ```powershell
   wsl --install
   ```

2. Install [Docker Desktop](https://docs.docker.com/desktop/setup/install/windows-install/). In its settings, under **Resources > WSL integration**, turn on Ubuntu.
3. WSL uses half of your memory unless told otherwise, which is 8 GB on a 16 GB computer. To change it, see [Microsoft's guide to `.wslconfig`](https://learn.microsoft.com/en-us/windows/wsl/wsl-config).
4. Open **Ubuntu** from the Start menu. From here on, use this window for every command, and follow the **Linux** steps, skipping Docker.

Keep the project in your Linux home folder, not under `/mnt/c`. Windows can change the line endings in files there, which breaks the scripts.

</details>

<details>
<summary><b>Linux</b> (Ubuntu or Debian)</summary>

1. Install [Docker Engine](https://docs.docker.com/engine/install/), and [allow your user to run it](https://docs.docker.com/engine/install/linux-postinstall/).
2. Install the basics:

   ```bash
   sudo apt update && sudo apt install -y git make curl openssl python3 perl xclip
   ```

3. Install the four tools with the script under **Install the tools without Homebrew**, further down.

</details>

| Tool | What it is for |
|---|---|
| [kind](https://kind.sigs.k8s.io) | Runs a Kubernetes cluster inside Docker |
| [kubectl](https://kubernetes.io/docs/reference/kubectl/) | Talks to a Kubernetes cluster |
| [Helm](https://helm.sh) | Installs packaged software into a cluster |
| [Kargo CLI](https://docs.kargo.io) | Talks to Kargo |

<details>
<summary><b>Install the tools without Homebrew</b> (Intel Mac, Linux, WSL)</summary>

This downloads the versions this project was tested with into `~/.local/bin`, a folder for your own programs. It works out your system and processor by itself.

```bash
OS=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m | sed 's/x86_64/amd64/; s/aarch64/arm64/')
mkdir -p ~/.local/bin && cd ~/.local/bin

curl -fLo kind    "https://kind.sigs.k8s.io/dl/v0.33.0/kind-$OS-$ARCH"
curl -fLo kubectl "https://dl.k8s.io/release/v1.37.4/bin/$OS/$ARCH/kubectl"
curl -fLo kargo   "https://github.com/akuity/kargo/releases/download/v1.12.10/kargo-$OS-$ARCH"
curl -fL "https://get.helm.sh/helm-v4.3.3-$OS-$ARCH.tar.gz" | tar -xz --strip-components=1 "$OS-$ARCH/helm"
chmod +x kind kubectl kargo helm
```

Then let your terminal find them. Use `~/.zshrc` on macOS and `~/.bashrc` on Linux or WSL, and open a new terminal afterwards:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
```

</details>

### 2. Get the code

```bash
git clone https://github.com/CollinSchuster/shortenURL-gitops.git
cd shortenURL-gitops
```

New to Git? See [How to clone this repo](#how-to-clone-this-repo).

> **To change anything, make your own copy first.** Argo CD follows the repo named in the files, not the folder on your computer. With a plain clone, your cluster runs whatever is on *this* repo's `main`, now and after any future change here. That is fine for a look around. To push your own changes or run the demo, first follow [Use it for your own project](#use-it-for-your-own-project).

### 3. Go to the project folder

**Run every command from here on in the main `shortenURL-gitops` folder.** The path depends on where you cloned it. These are examples, so change `projects` to your own folder:

| System | Example |
|---|---|
| macOS, Linux, WSL | `cd ~/projects/shortenURL-gitops` |
| Windows PowerShell (Git commands only) | `cd $HOME\projects\shortenURL-gitops` |

You are in the right place if `ls` lists a `Makefile` and a folder called `envs`.

### 4. Create the cluster

```bash
make up
```

This creates the cluster and installs every tool in it. The first run downloads a lot, so give it some time. If it stops halfway, for example because your connection dropped, run it again: it continues where it left off.

### 5. Open the three windows

You need three terminal windows, all in the project folder. The first two hold a tunnel open, so they stay busy until you press Ctrl-C.

![Three terminal windows with numbered steps](docs/images/three-terminals.svg)

*macOS example. The numbers match the steps below. Step 3 is different on other systems.*

**① Window 1: the dashboard**

```bash
make dashboard
```

This opens a tunnel to Grafana, which draws the charts. Leave it running and open **http://localhost:3000** in your browser. No sign-in is needed.

![The Grafana dashboard](docs/images/dashboard.jpg)

*The dashboard after a load test in prod. The top row shows the share of successful requests, how much of the allowed failure is left, the response time and the number of requests.*

**② Window 2: Argo CD**

```bash
make argocd
```

This opens a tunnel to Argo CD, which shows what is deployed. Leave it running and open **https://localhost:8081**.

Your browser will warn you about the certificate, because your cluster made its own. For this address on your own computer you can continue: choose **Advanced**, then **Proceed**. In Safari, choose **Show Details**, then **visit this website**.

**③ Window 3: copy the Argo CD password**

Your cluster made a random password when it was installed. This copies it without showing it:

macOS:

```bash
kubectl --context kind-gitops -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | pbcopy
```

Linux:

```bash
kubectl --context kind-gitops -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | xclip -selection clipboard
```

Windows (in the Ubuntu window):

```bash
kubectl --context kind-gitops -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | clip.exe
```

Reading from left to right: `kubectl ... get secret` asks the cluster for the password, `base64 -d` decodes it, and the last part puts it on your clipboard. Sign in as `admin` and paste it.

**④ Window 3: check that everything is running**

```bash
make status
```

Every line should say `Synced` (the cluster matches Git) and `Healthy` (it is working). After a restart this can take a few minutes.

**⑤ Window 3: send some traffic**

```bash
make load ENV=prod
```

This sends 20 requests a second to prod for 5 minutes, then stops by itself. Watch the dashboard move.

**What next?** Follow the [three-minute demo](docs/DEMO.md), or try these in window 3:

| Command | What it does |
|---|---|
| `make help` | Lists every command |
| `make policytest` | Offers the cluster good and bad pods, and shows which it refuses |
| `make gameday` | Breaks four things in staging and records what users would notice. Takes about 8 minutes |
| `make lint` | Checks the Helm chart for mistakes |
| `kubectl --context kind-gitops -n prod port-forward svc/shortener 8080:80` | Opens the app itself at http://localhost:8080/docs |

### 6. Stop

Press Ctrl-C in windows 1 and 2, then quit Docker Desktop to free the memory. The cluster comes back when you open Docker again.

To delete the cluster **and all its data**, run `make down`.

## How a change reaches the cluster

Argo CD deploys whatever is on the `main` branch **on GitHub**. Work on another branch, or a commit you have not pushed, changes nothing in the cluster.

```mermaid
gitGraph
  commit id: "version 1"
  commit id: "version 2" tag: "running now"
  branch my-change
  commit id: "try an idea"
  commit id: "fix a typo"
  checkout main
  merge my-change id: "merge" tag: "Argo CD deploys this"
```

If someone changes the cluster by hand, Argo CD changes it back. To undo a release, undo the commit with `git revert`.

**Check that you are on `main`.** The command is the same everywhere:

```bash
git branch --show-current
```

To have the terminal decide for you:

macOS, Linux or WSL (zsh or bash):

```bash
[ "$(git branch --show-current)" = main ] && echo "on main" || echo "not on main"
```

Windows PowerShell:

```powershell
if ((git branch --show-current) -eq "main") { "on main" } else { "not on main" }
```

Windows Command Prompt:

```bat
git branch --show-current | findstr /x main >nul && echo on main || echo not on main
```

Not on `main`? Run `git switch main`.

**Check that the cluster runs your latest commit.** The commit from the first command should match the `COMMIT` column of the second:

```bash
git fetch && git rev-parse origin/main
make status
```

**Check that Argo CD follows *your* repo,** and not this one:

```bash
kubectl --context kind-gitops -n argocd get application root -o jsonpath='{.spec.source.repoURL}'
```

## Use it for your own project

There are two steps. First make the pipeline yours with the URL shortener still in it, and check that it works. Then swap in your app. Doing both at once makes it hard to tell which one broke.

### Make the pipeline yours

1. On GitHub, **fork** both repos: [shortenURL-app](https://github.com/CollinSchuster/shortenURL-app/fork) and [shortenURL-gitops](https://github.com/CollinSchuster/shortenURL-gitops/fork). A fork is your own copy, which you can change. You can rename either one in its GitHub settings.
2. In your **app** fork, open the **Actions** tab and turn on workflows, which GitHub switches off in forks. Then start a first build:

   ```bash
   git clone https://github.com/<your-username>/shortenURL-app.git
   cd shortenURL-app
   git commit --allow-empty -m "ci: first build"
   git push
   ```

3. Wait for the build to finish. On your GitHub profile, open **Packages**, choose the new image, and make sure it is **public** in its package settings. Your cluster has no password for private images.
4. In your **gitops** fork, replace the old names with yours. Change the first three lines, then run it all in the main folder of your clone:

   ```bash
   USER_NAME=your-username
   APP_REPO=shortenURL-app
   GITOPS_REPO=shortenURL-gitops

   SHA=$(git ls-remote "https://github.com/$USER_NAME/$APP_REPO.git" refs/heads/main | cut -f1)
   IMAGE_OWNER=$(echo "$USER_NAME" | tr '[:upper:]' '[:lower:]')
   IMAGE_NAME=$(echo "$APP_REPO" | tr '[:upper:]' '[:lower:]')
   export USER_NAME APP_REPO GITOPS_REPO SHA IMAGE_OWNER IMAGE_NAME

   find argocd charts envs kargo policies scripts -type f -print0 | xargs -0 perl -pi -e '
     s{(tag: |shortenurl-app:)[0-9a-f]{40}}{$1$ENV{SHA}}g;
     s{ghcr\.io/collinschuster/shortenurl-app}{ghcr.io/$ENV{IMAGE_OWNER}/$ENV{IMAGE_NAME}}g;
     s{ghcr\.io/collinschuster/}{ghcr.io/$ENV{IMAGE_OWNER}/}g;
     s{CollinSchuster/shortenURL-gitops}{$ENV{USER_NAME}/$ENV{GITOPS_REPO}}g;
     s{CollinSchuster/shortenURL-app}{$ENV{USER_NAME}/$ENV{APP_REPO}}g;
   '
   ```

   The first of the five replacements points every environment at the image you just built. The old images are signed by this repo's build, so your cluster would refuse them.
5. Look over the changes with `git diff`. Every `tag:` should have a long version number after it. If one is empty, check your username and repo name. Then commit and push them. **Push before the next step,** because Argo CD reads from GitHub.
6. Run `make up`.
7. Let Kargo commit to your fork. Make a [fine-grained GitHub token](https://github.com/settings/personal-access-tokens/new) with access to **only** your gitops repo, **Contents: read and write**, and an expiry of 90 days or less. Then run this and paste the token when asked:

   ```bash
   scripts/kargo-credentials.sh
   ```

From now on, a push to your app repo reaches dev and staging by itself. **To approve a version for prod:**

1. Run `make load ENV=prod`, so there is traffic to judge it by.
2. In a free window, run `make kargo` and open https://localhost:8082. Continue past the certificate warning, as you did for Argo CD.
3. Sign in as the admin. To copy the password on macOS, run this (on other systems, change the last word as in step ③ of the quick start):

   ```bash
   kubectl --context kind-gitops -n kargo get secret kargo-admin-password -o jsonpath='{.data.password}' | base64 -d | pbcopy
   ```

4. Open the `shortener` project. On the `prod` stage, choose the truck icon and **Promote**, select the version, and confirm.

### Swap in your own app

Your app must provide what the pipeline checks:

| The pipeline expects | Used for | Where to change it |
|---|---|---|
| A web server on port 8000 | Receiving traffic | `charts/shortener/templates/rollout.yaml` |
| `/healthz` and `/readyz` | Knowing when a copy is alive and ready | The same file |
| `/metrics` with `http_requests_total` and `http_request_duration_seconds` | Judging a release | `charts/shortener/templates/analysis.yaml` and `monitoring/` |
| The pages `/links` and `/{code}` | The tests, the traffic and the reliability numbers | `kargo/config/smoke-test.yaml`, `chaos/load.js`, `analysis.yaml` and `monitoring/` |
| To run without root, and without writing to its own disk | Security rules | Your `Dockerfile` |

### What is safe to rename

| Rename | Safe? |
|---|---|
| The folder you cloned into | Yes. Nothing depends on it |
| Your GitHub repos | Yes, if you repeat step 4 above. The image signature contains the repo's name |
| The folders inside this repo, such as `envs/` or `charts/` | Only together with the paths in `argocd/apps/`, `scripts/` and the `Makefile` |
| `shortener` inside the files | Leave it until everything works. The network rules, metrics and Kargo all look for that name, and a missed one can fail without an error message |

### Before you use it for real work

| Caution | Why |
|---|---|
| **Do not run your cluster from someone else's repo,** including this one | Whoever can push to that repo decides what runs on your computer |
| **Never commit a password or token** | Git keeps history. Deleting it later does not remove it from old commits or from copies other people made |
| **Do not open these pages to the internet** | Anyone could read the dashboard, which has no sign-in, and Argo CD has one shared admin account |
| **Do not install Chaos Mesh in a production cluster without thinking it through** | It is built to break things, and part of it runs with full access to the machine |
| **Remove the fault switches from your own app** | `FAULT_ERROR_RATE` makes the app fail on purpose. It is useful here and a risk in production |
| **Do not publish the URL shortener as it is** | It has no sign-in and no request limit. Anyone could fill its storage, or hide harmful links behind your address |
| **Do not treat kind as a production cluster** | It is made for testing. For real users, use a managed cluster or one that a team looks after |

## Layout

| Folder | What goes in it |
|---|---|
| `cluster/` | The description of the local Kubernetes cluster: one node, at a fixed Kubernetes version. `kind` reads it to create the cluster inside Docker |
| `charts/` | The **Helm chart** for the app and its Redis. A chart is a template for Kubernetes files with blanks to fill in, so three environments can share one set of files. It covers how many copies run, the network rules and how a release is judged |
| `envs/` | What fills in those blanks: one folder each for dev, staging and prod. `values.yaml` holds settings, such as "prod runs 2 to 4 copies". `image.yaml` holds one line, the version to run. **Changing that line is a deployment** |
| `argocd/` | Which parts of this repo Argo CD deploys, and where. `apps/` has one file for each thing it deploys, and `projects.yaml` limits what each may create |
| `kargo/` | How a version moves from dev to staging to prod. In `config/`, the **warehouse** says where to look for new images, the **stages** are the environments in order, and the **smoke test** is the 30-second check between them |
| `policies/` | **Kyverno** settings (Kyverno is the cluster's doorman: it checks each new pod against rules, and refuses those that break them). The rules are in `rules/`. For example, *"every container needs a memory limit"* stops one faulty app from using up all the memory |
| `monitoring/` | Settings for **Prometheus** (collects numbers from the app every 5 seconds), **Grafana** (draws them) and **Argo Rollouts** (acts on them), plus the dashboard itself |
| `chaos/` | Four **Chaos Mesh** experiments that break something in staging on purpose, such as stopping Redis, and the **k6** script that sends test traffic |
| `scripts/` | The scripts behind the `make` commands. `up.sh` builds everything and lists the exact version of each tool |
| `docs/` | The documents below |

### What is in `docs/`

| File | What it is for | What it records |
|---|---|---|
| [`DEMO.md`](docs/DEMO.md) | Showing the pipeline to someone in three minutes | The steps, the commands and what to say |
| [`GLOSSARY.md`](docs/GLOSSARY.md) | Looking up a term | Every term, as it is used in this project |
| [`SLO.md`](docs/SLO.md) | Defining "reliable enough" (SLO stands for service level objective) | The targets: 99.5% of requests succeed, and 95% finish within 300 ms. Also how to undo a release |
| [`gamedays/`](docs/gamedays) | Planned failure tests | For each experiment: requests sent, requests failed, success rate, response time and how long the failures lasted |
| [`postmortems/`](docs/postmortems) | Unplanned problems | The impact, cause, fix and lessons. The one so far: Grafana's memory limit led prod to refuse at least 108 test requests in about 4 seconds |
| [`adr/`](docs/adr) | Why it is built this way (ADR stands for architecture decision record) | Eight short decisions, each with the reason and the cost |

<details>
<summary>The eight decisions</summary>

| Decision | In short |
|---|---|
| [1. Two repos](docs/adr/0001-two-repos.md) | Code and deployment are kept apart, so a rollback is one small commit |
| [2. CI never deploys](docs/adr/0002-ci-never-deploys.md) | The build publishes an image and stops, so it needs no access to the cluster |
| [3. Namespaces as environments](docs/adr/0003-namespaces-as-environments.md) | Three clusters do not fit in 8 GB, so the environments share one |
| [4. Minimal images](docs/adr/0004-minimal-images.md) | Fewer packages, so fewer security holes. Each is named after the commit it came from |
| [5. Redis for links](docs/adr/0005-redis-for-links.md) | All copies of the app must see the same links |
| [6. Canary releases](docs/adr/0006-canary-releases.md) | Real requests decide whether a new version stays |
| [7. Signed images only](docs/adr/0007-signed-images-only.md) | Uploading an image is not enough to run it |
| [8. Wait before testing](docs/adr/0008-wait-before-testing.md) | A test must run against the new version, not the old one |

</details>

## How to clone this repo

**Cloning** copies a repo to your computer, together with its history. You need [Git](https://git-scm.com/downloads). To check that you have it, run `git --version`.

**macOS (zsh) and Linux or WSL (bash)**

```bash
mkdir -p ~/projects
cd ~/projects
git clone https://github.com/CollinSchuster/shortenURL-gitops.git
cd shortenURL-gitops
ls
```

**Windows (PowerShell)**, for reading and editing the files. To *run* the project on Windows, clone it inside WSL with the commands above.

```powershell
New-Item -ItemType Directory -Force "$HOME\projects"
cd "$HOME\projects"
git clone https://github.com/CollinSchuster/shortenURL-gitops.git
cd shortenURL-gitops
dir
```

**Windows (Command Prompt)**

```bat
mkdir "%USERPROFILE%\projects"
cd /d "%USERPROFILE%\projects"
git clone https://github.com/CollinSchuster/shortenURL-gitops.git
cd shortenURL-gitops
dir
```

Line by line: make a folder for your projects, go into it, copy the repo, go into the copy, and list what is there.

| Later on | Command |
|---|---|
| Get the newest version | `git pull` |
| Clone your own fork | The same commands, with your username in the address |

| If you see | Then |
|---|---|
| `command not found: git`, or `git is not recognized` | Install Git, then open a new terminal |
| `destination path already exists` | You have already cloned it. Go into that folder and run `git pull` |
| `Permission denied` when pushing | You are pushing to this repo, not to your fork. Check the address with `git remote -v` |
