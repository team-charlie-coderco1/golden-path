# Teardown log

One entry for every teardown. This is the proof that we tore the cluster down between sessions, in the right order, and that nothing was left billing.

How to tear down: see [`teardown.md`](teardown.md). About the check script: see [`verify-clean.md`](verify-clean.md).

**How to fill it in:**
- Add a new row at the **bottom** of the table. Don't edit old rows.
- *Started by* is who started the destroy. *Approved by* is the second person who approved it in `destroy-platform`.
- *Order followed* is `yes` only if you did the steps in the order in `teardown.md`: before-check, apps deleted, load balancers and disks checked, destroy, after-check.
- *Result* is `CLEAN (exit 0)`, or a short note on what was left and how you removed it.
- Under the table, add a section for that date with the **before** and **after** output of `scripts/verify-clean.sh`. Search both for the first two numbers of the public access address before you paste them.
- List every command you ran by hand (for example, `kubectl delete`) under the entry, with the time and why. Write `none` if there were none.
- Add the spend check line the next day.

| Date | Started by | Approved by | Order followed | Run link | Result |
|---|---|---|---|---|---|
| | | | | | |

---

## Entry template (copy under the table for each teardown)

### YYYY-MM-DD

Stop time (for the cost report): HH:MM

Manual commands:
- HH:MM `kubectl delete application root -n argocd`
- HH:MM `kubectl delete applicationset --all -n argocd`
- HH:MM `kubectl delete application --all -n argocd`

Before (expect exit 1):
```
<paste the output of scripts/verify-clean.sh>
```

After (expect exit 0):
```
<paste the output of scripts/verify-clean.sh>
```

Spend check (next day): <date, what Cost Explorer showed>