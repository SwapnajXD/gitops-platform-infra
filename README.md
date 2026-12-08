# gitops-platform-infra

Ansible bootstrap for Argo CD on the existing single-node K3s host `hermes`.
The playbook does not install or configure K3s, Docker, host packages, or the
firewall. **K3s itself is not managed yet.**

## Prerequisites

- Run Ansible from the workstation with `ansible`/`ansible-playbook` installed.
- `hermes` must resolve over SSH, and user `ops` must be able to use sudo.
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
  add the verified host key to the `argocd-ssh-known-hosts-cm` ConfigMap in the
  `argocd` namespace (for example, with `kubectl edit -n argocd configmap
  argocd-ssh-known-hosts-cm`). Do not trust unauthenticated `ssh-keyscan`
  output by itself. The playbook deliberately does not embed a host key.

## Run

Pass the selected Argo CD release tag at runtime. The playbook requires a
non-empty tag beginning with `v`.

Preview the playbook:

```sh
ansible-playbook playbooks/argocd.yml --check \
  --ask-become-pass \
  -e argocd_deploy_key_path="$HOME/.config/gitops-platform/argocd_deploy_key" \
  -e argocd_version=vX.Y.Z
```

Check mode skips command tasks that cannot predict changes. It validates the
Ansible plan and required key path, but it does not contact Kubernetes or
confirm that the host is reachable. Run the actual play only after reviewing
the plan:

```sh
ansible-playbook playbooks/argocd.yml \
  --ask-become-pass \
  -e argocd_deploy_key_path="$HOME/.config/gitops-platform/argocd_deploy_key" \
  -e argocd_version=vX.Y.Z
```

Or use `make argocd ARGOCD_VERSION=vX.Y.Z`. `KEY` defaults to
`$HOME/.config/gitops-platform/argocd_deploy_key`; override it with
`make argocd ARGOCD_VERSION=vX.Y.Z KEY=/path/to/key`.
`make check` runs the syntax check and runs `ansible-lint` when it is installed.

After bootstrap, port-forward from the workstation:

```sh
kubectl -n argocd port-forward svc/argocd-server 8080:80
```

Fetch the initial admin password on Hermes without displaying it in Ansible
output:

```sh
ssh ops@hermes "sudo k3s kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
```

## Host changes

The play creates the `argocd` namespace, installs the upstream non-HA Argo CD
manifest with server-side apply, disables Dex, sets modest CPU and memory
requests/limits for the six main workloads (including the application-controller
StatefulSet), configures the server for
insecure HTTP behind a future TLS ingress, and registers the private config
repository using the runtime-provided deploy key. Its only read outside that
namespace is checking node readiness. Applying the upstream installation also
creates Argo CD's cluster-scoped CRDs and related cluster-wide RBAC resources.

No Argo CD Applications, ingress, host entries, or k3s installation are
managed here.

## Uninstall

This removes Argo CD and its namespaced state, including repository credentials:

```sh
sudo k3s kubectl delete namespace argocd
```

The CRDs are cluster-scoped and can contain custom resources. **Deleting them
removes those resource definitions and may delete all corresponding custom
resources across the cluster.** Review what exists first, then delete only the
Argo CD CRDs if a full removal is intended:

```sh
sudo k3s kubectl get crd | grep '\.argoproj\.io$'
sudo k3s kubectl delete crd <reviewed-argocd-crd-names>
```

## Bumping Argo CD

Choose a stable upstream release tag, review its release notes, then pass the
new tag with `make argocd ARGOCD_VERSION=vX.Y.Z`. The playbook downloads the
corresponding upstream installation manifest on Hermes at run time.
