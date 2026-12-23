# Plan: Certified Kubernetes, then DevSecOps

Do the steps in order. Finish one before starting the next.

## Step 1: Get ready (Dec 3–6)

**Why:** the exam sale ends Dec 4, and a booked date keeps you moving.

1. Buy the CKA + CKAD + CKS bundle ($498, code `BFCM26BUN`).
2. Book CKA for Jan 16–17.
3. Install the `cilium`, `hubble` and `argocd` CLIs.

## Step 2: Terraform, track P (Dec 7–16)

**Why:** it's the biggest gap on your CV, and many DevOps jobs ask for it.

1. Follow P1–P3 in the `platform` repo. Start at P1 Step 7, the files before it are already there.
2. When you create `gke-down.sh`, add this after its `cd` line, so it can't delete things on the wrong cluster:
   ```bash
   [[ $(kubectl config current-context) == "gke_${PROJECT_ID}_"* ]] || { echo "wrong context" >&2; exit 1; }
   ```
3. Practise what the articles skip: move the network into a module, fix a change made by hand in the console, and `import` a resource.

**Done when:** you can explain every resource without notes.

## Step 3: Networking, track Q (Dec 17–20)

**Why:** Gateway API and NetworkPolicy are also on the CKA exam.

1. Follow Q1–Q3.
2. Break the DNS policy and find the dropped traffic in Hubble.

**Done when:** you can write a default-deny policy from memory.

## Step 4: Argo CD, track R (Dec 21–27)

**Why:** you already know Argo CD, so this is quick. It's also the base for every later track.

1. Follow R1–R3.
2. Push a broken manifest and recover using only Git.
3. Build the 3 kubeadm VMs from [3_cka_cks.md](3_cka_cks.md). If time is short, do this first, because CKA needs them.

**Done when:** you can go from no cluster to a running API, and the VMs are up.

## Step 5: CKA (Dec 28–Jan 17)

**Why:** it proves you can run a cluster, not only build for one. CKS also requires it.

1. Follow Weeks 1–4 of [3_cka_cks.md](3_cka_cks.md).
2. If you score under 70% on the second killer.sh session, move the exam by a week.

**Done when:** you pass.

## Step 6: CKAD, and start applying (Jan 18–31)

**Why:** it overlaps with CKA, so do it while that's fresh. With CKA and Terraform done, you're ready to apply for DevOps roles.

1. Practise speed with `kubectl`, then take the exam.
2. Add CKA and the lab to your CV. Label the lab as a lab.
3. Start applying.

**Done when:** you pass and the first applications are out.

## Step 7: Secrets and CI/CD, tracks S and T (Feb 1–14)

**Why:** this is where DevOps turns into DevSecOps: no secrets in Git, no static keys in CI, and scanned and signed images.

1. Follow S1–S3, then T1–T4.

**Done when:** a signed image reaches the cluster through a PR.

## Step 8: CKS and cluster security, track U (Feb 15–Mar 14)

**Why:** CKS is the cert that matters most for DevSecOps, and U shows you can use the same ideas on a real platform.

1. Follow Weeks 5–9 of [3_cka_cks.md](3_cka_cks.md).
2. Follow U1–U3 alongside it.

**Done when:** you pass.

## Step 9: Day 2, track V (Mar 15–28)

**Why:** monitoring, scaling and backups are daily DevOps work. It's last because you already know most of the monitoring part.

1. Follow V1–V3.

**Done when:** you restore a backup into an empty cluster.

## Guidelines

- **Type it, don't paste it.** You remember what you had to think about.
- **Break something after every step.** Interviewers ask what went wrong and how you fixed it.
- **Write three lines in the `platform` README each time:** what broke, how you found it, the fix.
- **Follow the articles, not goplusplus.** The two no longer match.
- **Destroy GKE the same day.** It costs money while it runs.
- **If you fall behind, move the dates and keep the order.** Skip V first. Never skip the Terraform practice or the kubeadm VMs.
- **Don't add anything new until CKS is done.** That means no `/sim`, Crossplane, EKS or AWS certs.
