# Schedule: Dec 2026 – Mar 2027 (DevOps first, then DevSecOps)

What to do and when. The CKA/CKS details are in [3_cka_cks.md](3_cka_cks.md), the lab steps are the P–V tracks on the `/platform` page. Where the dates here and in the other files differ, this one wins.

- **Goal:** CKA, CKAD and CKS, plus a platform lab I built and broke myself.
- **Pace:** planned at 25 h/week. I have 25–30, so anything above 25 is buffer.
- **Lab repo:** `platform`, built by following the articles. Don't copy from goplusplus, it has drifted from them.

## Before starting (Dec 3–6)

- [ ] Buy the CKA + CKAD + CKS bundle: $498 with code `BFCM26BUN`, ends Dec 4, 23:59 UTC. Check the 12-month and retake terms before paying.
- [ ] Book CKA for the weekend of Jan 16–17. Book CKAD and CKS after passing it.
- [ ] Install the `cilium`, `hubble` and `argocd` CLIs.
- [ ] When P3 adds `gke-down.sh`, put this after its `cd` line. Without it, the script deletes every PVC in whatever cluster kubectl points at:
  ```bash
  [[ $(kubectl config current-context) == "gke_${PROJECT_ID}_"* ]] || { echo "wrong context" >&2; exit 1; }
  ```
- [ ] Start floci: `cd ~/workspace/platform && docker compose up -d`, then continue from P1 Step 7. P1 isn't applied on this machine yet.

## Schedule

| Dates | Work | Done when |
|---|---|---|
| Dec 7–13 | P1–P3, floci then real GKE | Cluster created and destroyed twice, billing alert set |
| Dec 14–20 | Terraform drills, Q1–Q3 and drills | Drift fixed, import done, policies written from memory |
| Dec 21–27 | R1–R3 and drills, build the kubeadm VMs | Empty kind cluster to running API, kubeadm cluster up |
| Dec 28–Jan 17 | CKA: Weeks 1–4 of [3_cka_cks.md](3_cka_cks.md) in three weeks | **CKA** |
| Jan 18–31 | CKAD, start S, **start applying** | **CKAD** |
| Feb 1–14 | Finish S, all of T | Signed image delivered by PR |
| Feb 15–Mar 14 | CKS: Weeks 5–9 of [3_cka_cks.md](3_cka_cks.md) in four weeks, plus U | **CKS** |
| Mar 15–28 | V, catch up, polish the README | Backup restored into an empty cluster |

Dec 21–27 is the tightest week. If it slips, finish the VMs first: CKA needs them, and R doesn't block anything until S.

## Drills

After each one, add three lines to the `platform` README: what broke, how I found it, the fix.

### P: Terraform (the most important ones)
- [ ] Move the network into a module with `moved` blocks, with no resources recreated.
- [ ] Change the subnet in the GCP console, then find and fix the drift.
- [ ] Remove a resource from state and `import` it back.
- [ ] Run `fmt`, `validate` and `trivy config` on every PR.

### Q: networking
- [ ] Install Cilium before the Gateway API CRDs, then diagnose it.
- [ ] Break the DNS policy and find the drop in Hubble.
- [ ] Add default-deny to a second namespace from memory. The lab only covers `api`.

### R: Argo CD
- [ ] Push a broken manifest, then recover using only Git.
- [ ] Make a wave 0 app unhealthy and find why `root` is stuck. Needs the `secrets` switch on, so do it with S1.
- [ ] Upgrade Argo CD one minor version with a commit.
- [ ] Explain why GKE follows the `env/gke` branch, and when a folder per environment is better.

Kubernetes 1.33 and Argo CD 3.1, the versions the lab pins, are out of support. Keep them for the first pass, then upgrade as practice.

## A typical week (25 h)

- **Weekdays, 4 h each:** 3 h hands-on, 45 min breaking and fixing things, 15 min writing it up.
- **Weekend, 5 h on one day:** rebuild that week's work from scratch without notes. The other day is off.

## Rules

- **Moving an exam:** under about 70% on the second killer.sh session for CKA means move it a week. The retake is a safety net, not the plan.
- **Behind schedule:** cut V first, then S3. Keep the Terraform drills and the kubeadm work.
- **Extra hours:** more drills, not new tools.
- **Interviews:** up to 5 h a week, and V can slip.
- **GKE:** destroy it the same day.
- **Dec 20:** compare real hours with the plan. If P and Q took much longer, move the CKA date.

## Not now

- `/sim`, Crossplane and the EKS build from [2_platform.md](2_platform.md). GKE covers the Terraform practice.
- AWS certs. Look at them again after CKS.
- KCNA, KCSA and CKNE, unless I decide I want the Kubestronaut title.
