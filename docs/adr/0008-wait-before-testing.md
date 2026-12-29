# 8. Wait for every new copy before testing it

**Decision:** a promotion waits until Argo CD reports the app healthy, so every new copy is running, before the smoke test starts.

**Why:** Argo CD finishes a sync once Kubernetes accepts the change, while the old copies are still answering. On the first promotion to staging, on 28 December 2026, the test started 17 seconds before the first new copy was ready and 32 seconds before the last. It passed, partly against the old version.

**Cost:** a promotion takes as long as the slowest copy needs to start. A copy that never starts holds the promotion up, which is what a gate should do.

**It paid off the same evening:** a mistake in the signature rule made the cluster refuse a new version in dev. The promotion waited instead of testing the old copy and passing, and carried on by itself once the rule was fixed.
