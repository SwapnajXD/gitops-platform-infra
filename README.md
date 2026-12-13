# gitops-platform-infra

Ansible bootstrap for Argo CD on an operator-supplied k3s cluster. The independent GitOps platform temporarily used the existing single-node HomeLab host `hermes` for learning, testing and historical acceptance; it is not intended to remain permanently deployed there.
The playbook does not install or configure K3s, Docker, host packages, or the
firewall. K3s itself is outside this repository’s implemented scope.

See the [primary project README](https://github.com/SwapnajXD/gitops-platform-config#readme) for delivery architecture, final acceptance and operational limitations.

## Infrastructure architecture and ownership

The historical acceptance deployment reused the existing Hermes VM, single-node k3s, Traefik and Tailscale network. Athena Prometheus/Grafana/Loki and native Hermes Alloy also predate this project. These were temporary validation dependencies, not permanent project-owned infrastructure. A separate deployment supplies equivalent dependencies and adapts host-specific inventory and collector settings. Existing HomeLab infrastructure uses Terraform/Ansible workflows outside this repository; this repository does not provision those hosts or claim ownership of their state.

```mermaid
flowchart LR
  Operator[Operator workstation] -->|SSH and sudo| Ansible[Ansible bootstrap role]
  Existing[Operator-supplied k3s cluster] --> Argo[Non-HA Argo CD]
  Ansible --> Argo
  Argo --> Config[Configuration repository root and child Applications]
  Config --> Workloads[GitOps and DeployLab workloads]
  Existing --> Collector[External native Alloy]
  Collector --> Athena[External observability services]
```

## Repository structure and Terraform status

| Path | Purpose |
|---|---|
| `inventory/hosts.yml` | Hermes alias with private host/user supplied at runtime on the hardening branch |
| `inventory/group_vars/k3s.yml` | Cluster group variables |
| `playbooks/argocd.yml` | Bootstrap entry point |
| `roles/argocd_bootstrap/` | Release defaults, tasks and restart handler |
| `ansible.cfg` | Inventory/roles paths, host-key verification and interpreter settings |
| `Makefile` | Syntax/lint and bootstrap helpers |

There is **no Terraform directory, provider lockfile, state backend or environment root** in the implemented repository. Reproduction requires supplying an existing cluster, or provisioning one independently before this bootstrap. Optional AWS EKS is not deployed or implemented here. Do not infer VM adoption/import or infrastructure provisioning from the project architecture diagram.

## Prerequisites

- Run Ansible from the workstation with `ansible`/`ansible-playbook` installed.
- The inventory retains the `hermes` host alias. Set `HERMES_ANSIBLE_HOST` and `HERMES_ANSIBLE_USER` in your private shell/SSH setup. Safe examples are `192.0.2.10` and `ansible`; these are documentation values only. For the existing HomeLab, supply the actual SSH host and account locally. That account must be able to use sudo.
- K3s must already be healthy on Hermes. The playbook invokes `k3s kubectl`
  with privilege escalation. Sudo prompts for a password on each playbook run;
  Ansible does not store it.
- Create a passphrase-less Ed25519 deploy key outside the repositories, for
  example at `~/.config/gitops-platform/argocd_deploy_key`. Add its public key
  to the private `SwapnajXD/gitops-platform-config` repository as a read-only
  deploy key; leave **Allow write access** unticked. Never put the private key
  in this repository.
- Before Argo CD can clone the private repo over SSH, verify GitHub's current
  SSH host key fingerprints against GitHub's published documentation. Then
  confirm the verified host key is present in the `argocd-ssh-known-hosts-cm` ConfigMap after Argo installation and before repository reconciliation, in the
  `argocd` namespace (for example, with `kubectl edit -n argocd configmap
  argocd-ssh-known-hosts-cm`). Do not trust unauthenticated `ssh-keyscan`
  output by itself. The playbook deliberately does not embed a host key.

Do not commit operator-specific inventory overrides. The unmerged hardening branch ignores `inventory/hosts.local.yml`; until it is reviewed, keep private inventory overrides outside this working tree. The explicit playbook commands below supply host/user overrides on main.

## Run

Pass the selected Argo CD release tag at runtime. The playbook requires a
non-empty tag beginning with `v`.

Preview the playbook:

```sh
ansible-playbook playbooks/argocd.yml --check \
  --ask-become-pass \
  -e ansible_host="$HERMES_ANSIBLE_HOST" \
  -e ansible_user="$HERMES_ANSIBLE_USER" \
  -e argocd_deploy_key_path="$HOME/.config/gitops-platform/argocd_deploy_key" \
  -e argocd_version=vX.Y.Z
```

Check mode skips command tasks that cannot predict changes. It can still contact the host for fact gathering and checks the local key path; it does not establish successful Kubernetes bootstrap or repository authentication. Run the actual play only after reviewing the plan:

```sh
ansible-playbook playbooks/argocd.yml \
  --ask-become-pass \
  -e ansible_host="$HERMES_ANSIBLE_HOST" \
  -e ansible_user="$HERMES_ANSIBLE_USER" \
  -e argocd_deploy_key_path="$HOME/.config/gitops-platform/argocd_deploy_key" \
  -e argocd_version=vX.Y.Z
```

Or use `make argocd ARGOCD_VERSION=vX.Y.Z`. `KEY` defaults to
`$HOME/.config/gitops-platform/argocd_deploy_key`; override it with
`make argocd ARGOCD_VERSION=vX.Y.Z KEY=/path/to/key`.
`make check` runs the syntax check and runs `ansible-lint` when it is installed. On main, the bootstrap Make target uses the static inventory; use the explicit playbook commands above for private connection overrides until inventory hardening is reviewed.

After bootstrap, port-forward from the workstation:

```sh
kubectl -n argocd port-forward svc/argocd-server 8080:80
```

Retrieve the initial admin password through the operator-configured SSH host
and account. This writes it to a mode-`0600` local file instead of printing it
in terminal output; move it to a password manager and remove the temporary file
after use:

```sh
: "${HERMES_ANSIBLE_USER:=ansible}"
: "${HERMES_ANSIBLE_HOST:=hermes}"
umask 077
ssh "${HERMES_ANSIBLE_USER}@${HERMES_ANSIBLE_HOST}" \
  'sudo k3s kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d' \
  > "$HOME/.config/gitops-platform/argocd-initial-admin-password"
```

## Host changes

The play creates the `argocd` namespace, installs the upstream non-HA Argo CD
manifest with server-side apply, disables Dex, sets modest CPU and memory
requests/limits for the six main workloads (including the application-controller
StatefulSet), configures the server for
insecure HTTP for private port-forward access or an operator-managed TLS proxy, and registers the private config
repository using the runtime-provided deploy key. Its only read outside that
namespace is checking node readiness. Applying the upstream installation also
creates Argo CD's cluster-scoped CRDs and related cluster-wide RBAC resources.

No Argo CD Applications, ingress, host entries, or k3s installation are
managed here.

## Complete the GitOps bootstrap

After Argo is installed, verify repository SSH trust, rotate/store the initial admin credential and follow the config [setup instructions](https://github.com/SwapnajXD/gitops-platform-config/blob/main/docs/setup.md). Apply `gitops-bootstrap`, `gitops-platform` and `gitops-observability` AppProjects before the root Application. The Ansible role does not register these Applications. Root then discovers all five children; accepted final inventory is six Synced/Healthy Applications including root.

## Security and infrastructure dependencies

The bootstrap identity requires sudo and cluster installation privileges; CI must never inherit it. The upstream Argo manifest creates cluster-scoped CRDs/RBAC and is applied with `--force-conflicts`, so inspect resource ownership before rerunning against an existing installation. The role downloads a selected release tag rather than a checksum-verified vendored manifest. SSH access, working upstream GitHub access, DNS, sufficient cluster capacity and registry connectivity are external prerequisites.

Keep the Argo read-only deploy key outside Git, with restricted local permissions, separate from CI's config write key/token. Host-key verification stays enabled. Protect kubeconfig and observer credentials; do not publish private inventory, state, tfvars, environment files or key material. Public documentation uses generic connection values. No NetworkPolicy or host firewall enforcement is installed by this role.

## Backup and recovery

Existing monthly HomeLab VM backups were recorded; integrity, off-host copies and a full isolated VM restore remain unverified. Hermes uses SQLite, so recovery must preserve consistent database/WAL state as well as configuration and keys. See the [recovery runbook](https://github.com/SwapnajXD/gitops-platform-config/blob/main/docs/operations.md#backup-and-recovery-reference). Private VM identifiers, storage paths, firewall/systemd and networking details belong in HomeLab documentation. This project did not execute backup restoration, and bootstrap success does not prove disaster recovery.

## Actual implementation and branch status

Argo CD bootstrap on the existing cluster is complete within the accepted scope. Fresh-cluster provisioning, k3s lifecycle management, EKS and clean-room reproduction are not claimed. The historical Hermes acceptance topology was single-node; firewall and Alloy cold-boot behavior remain untested. The operator verified project retirement on 2026-12-13; shared Argo CD and k3s remain. Historical acceptance is not a current workload-availability report. This documentation agent records supplied evidence without repeating live checks. The wider project is functionally accepted with [documented limitations](https://github.com/SwapnajXD/gitops-platform-config/blob/main/docs/acceptance.md).

At closeout, local `codex/pre-publication-hardening` contains three unmerged commits above cached `main`: `f810a09` parameterizes inventory, `50714f8` documents protected password retrieval and `8488d96` extends credential ignores. The two implementation changes are relevant publication hardening; the README change should be retained. They were inspected, not merged. Environment-variable inventory instructions in this README describe that branch; main requires explicit connection overrides until hardening is reviewed. Their independent review/publication is separate from the final documentation-only commit.

## Project teardown and redeployment

Project teardown retires its Applications, workloads and dedicated integrations, **not the shared k3s/Argo CD/observability platform**. Follow the config [verified teardown evidence and interview redeployment runbook](https://github.com/SwapnajXD/gitops-platform-config/blob/main/docs/teardown-redeployment.md). Operator evidence confirms root disabled/deleted non-cascading, all five children removed through their cascading finalizers, and project resources retired on 2026-12-13. This documentation revision did not execute those operations.

Inventory upstream root ownership and finalizers before any later change. Detach root reconciliation without cascading the children, then retire project consumers and remove child Applications through their normal Argo finalizers. Keep the Argo controller running until cleanup completes. Pre-existing namespaces remain unless exclusive ownership and separate deletion approval are established.

Deleting `argocd` namespace or Argo CRDs is a full platform uninstall and is outside project teardown. Namespace removal destroys Argo namespaced state/repository credentials; CRD removal can delete custom resources across namespaces. Do not uninstall shared controllers, CRDs, their cluster RBAC or the cluster itself when retiring this project. The bootstrap installation's cluster-wide footprint is documented above for ownership review, not automatic removal.

Verified retained resources include k3s, Argo CD, Traefik, Docker, Tailscale, shared monitoring and empty project namespaces. The dedicated Argo repository credential and three project AppProjects were removed, along with observer renewal timer/script/kubeconfig/drop-ins and the Hermes nftables guard; k3s was not restarted. Native Alloy Docker logging was restored and validated. Eleven project alerts were removed and remote-write reception disabled; the original Prometheus data volume, eight healthy shared targets, Grafana interview dashboard and guarded Athena LAN endpoint were retained. Floci was already stopped; AWS project resources were untouched. Hermes observed memory usage fell from 3154 to 2921 MiB; these point observations do not prove an isolated or sustained resource footprint.

For redeployment, review target health/capacity and image availability, reuse retained shared Argo CD, recreate private read-only repository credentials and scoped AppProjects, restore observer access/renewal and NodePort protection, then register root last. Restore restricted remote-write reception without resetting the Prometheus volume, merge project collection into the restored Alloy Docker logging baseline, reload the eleven project rules and reuse/verify the retained dashboard. Follow the runbook to verify fresh telemetry while preserving shared services. A complete redeployment has not yet been verified. Adapt the current `hermes` inventory alias with explicit host/user overrides; host-independent bootstrap is reproducible intent, not a claim that clean-room provisioning was validated. Follow the config [setup](https://github.com/SwapnajXD/gitops-platform-config/blob/main/docs/setup.md) and reverify live state. Preserve all historical screenshots and acceptance evidence when retiring or recreating resources.

## Bumping Argo CD

Choose a stable upstream release tag, review its release notes, then pass the
new tag with `make argocd ARGOCD_VERSION=vX.Y.Z`. The playbook downloads the
corresponding upstream installation manifest on Hermes at run time.
