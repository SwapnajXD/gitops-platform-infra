.PHONY: check argocd

KEY ?= $(HOME)/.config/gitops-platform/argocd_deploy_key

check:
	ansible-playbook playbooks/argocd.yml --syntax-check
	@if command -v ansible-lint >/dev/null 2>&1; then ansible-lint; else echo "ansible-lint not installed; skipped"; fi

argocd:
	@test -n "$(ARGOCD_VERSION)" || (echo "Set ARGOCD_VERSION to a release tag, for example v3.x.y" >&2; exit 2)
	ansible-playbook playbooks/argocd.yml --ask-become-pass -e argocd_deploy_key_path=$(KEY) -e argocd_version=$(ARGOCD_VERSION)
