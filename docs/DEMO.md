# Three-minute demo

Shows a bad release reaching prod and undoing itself. It changes prod in this repo, so practise it once first.

## Before you start

Use three terminal windows, and run `cd` to the root of this repo in each. The first two keep running for the whole demo. The pages stop loading if you press Ctrl-C there.

1. **Window 1:** run `make dashboard`, then open http://localhost:3000 in a browser. No sign-in is needed.
2. **Window 2:** run `make argocd`, then open https://localhost:8081. The browser warns about the certificate, because this Mac made it itself. Continue past the warning for this address. Sign in as `admin`. To copy the password, run this in window 3:

   ```
   kubectl --context kind-gitops -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | pbcopy
   ```

3. **Window 3:** run `make status`. Every app should say `Synced` and `Healthy`.
4. **Window 3:** run `make load ENV=prod`. A release is judged on real traffic, so without this it pauses. The traffic lasts 5 minutes, so start the demo straight away.

## The demo

| Time | Do | Say |
|---|---|---|
| 0:00 | Show the diagram in the README | "Git is the only way to change what runs. CI builds and signs an image, but it has no access to the cluster. The cluster pulls its changes from Git." |
| 0:30 | Show the commits by `Kargo` in the history on GitHub | "Kargo found the new image, put it in dev, tested it, then did the same in staging. Each step is a commit, so there is a record of what ran and when." |
| 0:50 | In window 3, run the commands below the table | "Now I'll release something broken: one request in five will fail." |
| 1:10 | In Argo CD, click the `shortener-prod` tile | "Argo CD saw the commit. The new version gets about half of the traffic while the old one keeps running." |
| 1:30 | Show the dashboard, old and new versions side by side | "Prometheus compares the new version with the reliability target, 99.5% success." |
| 2:00 | Show the app turn `Degraded` in Argo CD | "It missed the target, so the release was undone. Nobody stepped in. When I measured this, it took 64 seconds from the push, and 96 of 7,200 requests failed." |
| 2:30 | In window 3, run `git revert --no-edit HEAD`, then `git push` | "The cluster is safe already. The revert makes Git agree with it." |

The broken release, for 0:50:

```
git pull
printf 'faults:\n  errorRate: 0.2\n' >> envs/prod/values.yaml
git commit -am "test(prod): release a version that fails 20% of requests on purpose"
git push
```

Argo CD checks Git once a minute, so the timing can shift by up to a minute. To save time, press **Refresh** in Argo CD after the push.

## Afterwards

Run `make status` and check that `shortener-prod` is `Synced` and `Healthy` again. Then press Ctrl-C in windows 1 and 2.

## Questions to expect

- **What if nobody is using prod during a release?** It pauses, because there is nothing to judge it by.
- **What is the weakest part?** Redis. Each environment has one, and losing it caused 11 seconds of errors in the [game day](gamedays/2026-12-25.md).
- **What went wrong while building it?** A memory limit that was slightly too low slowed the whole cluster. See the [postmortem](postmortems/2026-12-25-grafana-memory.md).
- **What did you find by checking a test that passed?** The staging test had started while an old copy was still answering, so it could have approved a version it hardly touched. Promotions now wait for every new copy first.
