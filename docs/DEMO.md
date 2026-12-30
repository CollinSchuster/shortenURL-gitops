# Three-minute demo

You release a broken version to prod on purpose, and watch the pipeline catch it and roll it back.

**Before your first demo**

- **Use your own fork.** The demo pushes to prod, so you need a copy you can push to. See [Use it for your own project](../README.md#use-it-for-your-own-project).
- **Run through it once alone.** The timing takes some getting used to.
- New to a word? The [glossary](GLOSSARY.md) explains every term.

## Set up (5 minutes before)

Your cluster must be running. If it isn't, follow the [quick start](../README.md#quick-start) first.

Open three terminal windows. In each one, go to the main `shortenURL-gitops` folder. Change `projects` to wherever you cloned it:

```bash
cd ~/projects/shortenURL-gitops
```

On Windows, use the Ubuntu (WSL) window for all of this. The commands are the same, apart from step ③.

![Three terminal windows with numbered steps](images/three-terminals.svg)

*macOS example. The numbers match the steps below.*

**① Window 1: the dashboard.** Leave it running, then open **http://localhost:3000**. No sign-in is needed.

```bash
make dashboard
```

**② Window 2: Argo CD.** Leave it running, then open **https://localhost:8081**. Your browser warns about the certificate, because your cluster made its own. Choose **Advanced**, then **Proceed** (in Safari, **Show Details**, then **visit this website**).

```bash
make argocd
```

**③ Window 3: copy the Argo CD password.** Sign in as `admin` and paste it.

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

**④ Window 3: check that all is well.** Every line should say `Synced` and `Healthy`.

```bash
make status
```

Also check that you are on `main` and up to date, because that is the branch Argo CD deploys:

```bash
git switch main && git pull
```

**⑤ Window 3: start the traffic, then start the demo straight away.** A release is judged on real requests, and the traffic stops after 5 minutes. Without it, the release pauses.

```bash
make load ENV=prod
```

## The demo

### 0:00 Show the diagram

**Do:** open the README on GitHub and point at the flowchart.

**Say:** "Git is the only way to change what runs. The build tests and signs an image, but it cannot log in to the cluster. The cluster pulls its changes from Git."

### 0:30 Show the history

**Do:** on GitHub, open the list of commits and point at the ones made by `Kargo`.

**Say:** "Kargo found a new image, put it in dev, tested it, then did the same in staging. Each step is a commit, so there is a record of what ran and when."

### 0:50 Release something broken

**Do:** in window 3, run these four commands.

```bash
git pull
printf 'faults:\n  errorRate: 0.2\n' >> envs/prod/values.yaml
git commit -am "test(prod): release a version that fails 20% of requests on purpose"
git push
```

They fetch the newest version, add a setting that makes one request in five fail, save it as a commit, and send it to GitHub.

**Say:** "I'm now releasing a version where one request in five fails."

### 1:10 Watch it arrive

**Do:** in Argo CD, choose the `shortener-prod` tile. If nothing happens within a few seconds, choose **Refresh**. Argo CD checks GitHub about once a minute, and this asks it to look now.

**Say:** "Argo CD saw the commit. The new version gets about half of the traffic, while the old one keeps running."

### 1:30 Watch it fail

**Do:** switch to the dashboard. A second line appears in **Failed requests by version**.

**Say:** "Prometheus measures the two versions side by side. The target is that 99.5% of requests succeed, and the new one is far below it."

### 2:00 Watch it roll back

**Do:** go back to Argo CD and wait for `shortener-prod` to say `Degraded`. Here that is good news: it means the release was rejected.

**Say:** "It missed the target, so the release was rolled back, and nobody had to step in. When this was measured, it took 64 seconds from the push, and 96 of 7,200 requests failed."

### 2:30 Clean up

**Do:** in window 3, run these.

```bash
git revert --no-edit HEAD
git push
```

`git revert` makes a new commit that undoes the last one, so the history still shows what happened.

**Say:** "Users are already safe on the old version. This makes Git agree with the cluster again."

## Afterwards

1. Run `make status` until `shortener-prod` says `Synced` and `Healthy` again. It can take a minute or two.
2. Press Ctrl-C in windows 1 and 2.
3. Quit Docker Desktop if you are finished for the day.

## If something looks wrong

| You see | Why | Do this |
|---|---|---|
| The page doesn't load | The tunnel is closed. This also happens after your computer sleeps | Run `make dashboard` or `make argocd` again |
| `connection refused` in the terminal | The cluster isn't running | Open Docker Desktop and wait a few minutes |
| The release says `Suspended` or paused | There was too little traffic to judge it by | Run `make load ENV=prod`, then revert and try again |
| `git push` is refused with `Permission denied` | You are pushing to the original repo | Use your own fork |
| `git push` is rejected with `fetch first` | Kargo made a commit in the meantime | Run `git pull --rebase`, then `git push` |

## Questions people ask

- **What if nobody uses prod during a release?** It pauses, because there is nothing to judge it by. An untested version never passes by default.
- **What is the weakest part?** Redis. Each environment has only one, and losing it caused 11 seconds of errors in the [game day](gamedays/2026-12-25.md).
- **What went wrong while building it?** The dashboard tool had slightly too little memory, which slowed the whole cluster. The [postmortem](postmortems/2026-12-25-grafana-memory.md) explains how it was found.
- **What did you learn from a test that passed?** The staging test had started while an old copy was still answering, so it could have approved a version it hardly touched. Releases now [wait for every new copy first](adr/0008-wait-before-testing.md).
- **What would you change for a real team?** Sign-in with work accounts, required reviews for prod, a separate cluster for prod, and alerts that reach someone. The [known limits](../README.md#known-limits) explain why.
