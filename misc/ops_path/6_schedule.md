# Plan: Certified Kubernetes, then DevSecOps, then AWS

Do the steps in order. Finish one before starting the next.

## Step 1: Get ready (Dec 3–6)

**Why:** the exam sale ends Dec 4, and a booked date keeps you moving.

1. Buy the CKA + CKAD + CKS bundle ($498, code `BFCM26BUN`).
2. Book CKA for Jan 23–24.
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

## Step 5: CKA (Dec 28–Jan 24)

**Why:** it proves you can run a cluster, not only build for one. CKS also requires it.

1. Follow Weeks 1–4 of [3_cka_cks.md](3_cka_cks.md), one per week.
2. If you score under 70% on the second killer.sh session, move the exam by a week.

**Done when:** you pass.

## Step 6: AWS, CI/CD, CKAD, and start applying (Jan 25–Feb 21)

**Why:** owning a CI pipeline is the other big gap on your CV, so close it while you apply. CKAD overlaps with CKA, so do it while that's fresh.

1. Add CKA and the lab to your CV, and start applying in the first week. Label the lab as a lab.
2. Set up a separate AWS account with a budget alert, then follow the AWS version of P1–P3. It ends with real EKS, up and destroyed the same day. T2 needs its state bucket and `shared/`.
3. Follow T1–T4, with the AWS version of T2. It doesn't need an EKS cluster, but T4 needs the `env/dev` branch, so create it from `main` by hand.
4. Stop T4 at the merged PR. The deploy to EKS comes in Step 7, because it needs the secrets.
5. Practise speed with `kubectl`, then take CKAD in the last week.
6. Add the pipeline to your CV.

**Done when:** Terraform has built and destroyed a real EKS cluster, CI signs an image and opens a PR with it, you pass CKAD, and the first applications are out.

## Step 7: Secrets, track S (Feb 22–28)

**Why:** this is where DevOps turns into DevSecOps: no secrets in Git, and the signed image from Step 6 runs on a real cluster.

1. Follow S1–S3 on EKS.
2. Bring up EKS dev and check that it runs the image from Step 6.

**Done when:** a signed image reaches the cluster through a PR.

## Step 8: CKS and cluster security, track U (Mar 1–28)

**Why:** CKS is the cert that matters most for DevSecOps, and U shows you can use the same ideas on a real platform.

1. Follow Weeks 5–9 of [3_cka_cks.md](3_cka_cks.md).
2. Follow U1–U3 alongside it, on EKS where they need a cloud cluster.

**Done when:** you pass.

## Step 9: Day 2, track V (Mar 29–Apr 11)

**Why:** monitoring, scaling and backups are daily DevOps work. It comes after CKS because you already know most of the monitoring part.

1. Follow V1–V3, on EKS where they need a cloud cluster.

**Done when:** you restore a backup into an empty cluster.

## Step 10: AWS Solutions Architect Associate (Apr 12–May 23)

**Why:** it gives you the broad AWS base that the DevOps exam builds on, and passing it halves the price of the next one.

1. Book SAA-C03 ($150).
2. Follow the exam guide domain by domain. [aws.md](../aws.md) covers most of the networking.
3. Build a VPC in 2 AZs with Terraform: ALB, private app, RDS. Break the route, the NACL and the security group one at a time, and find each fault.
4. Reach S3 and Secrets Manager through endpoints, without NAT.
5. Fail over RDS and restore a backup.
6. Build S3 -> SQS -> Lambda -> DynamoDB with a dead-letter queue.
7. Use the last 2 weeks for timed practice exams. If you score under 80% on new ones, move the exam by a week.

**Done when:** you pass.

## Step 11: AWS DevOps Engineer Professional (May 24–Jul 11)

**Why:** it's the AWS cert that matches the DevOps/platform role. It expects real AWS operations experience, so aim your applications at AWS companies. If your job doesn't use AWS, move it or skip it.

1. Check that DOP-C02 is still the current version, then book it ($150 with the SAA discount).
2. Ship the app you already run on EKS to ECS as well, with CodePipeline and a blue/green CodeDeploy. Push a bad release and let an alarm roll it back.
3. Spend 10–15 hours on CloudFormation, no more: change sets, drift, a failed update, a StackSet in two regions.
4. Make Config find a public S3 bucket, and let EventBridge and SSM Automation close it.
5. Use the last 2 weeks for timed practice exams, with the same 80% rule.

**Done when:** you pass.

## Guidelines

- **Type it, don't paste it.** You remember what you had to think about.
- **Break something after every step.** Interviewers ask what went wrong and how you fixed it.
- **Write three lines in the `platform` README each time:** what broke, how you found it, the fix.
- **Follow the articles, not goplusplus.** The two no longer match.
- **Destroy EKS and other AWS labs the same day.** They cost money while they run. The state bucket, KMS keys and ECR stay, for a small monthly cost.
- **AWS is the only cloud from now on.** Use EKS where an article uses GKE.
- **If you fall behind, move the dates and keep the order.** Skip V first, then DOP. Never skip the Terraform practice or the kubeadm VMs.
- **Don't add anything new until CKS is done.** That means no `/sim`, Crossplane or AWS certs. EKS is fine, it replaces GKE.
