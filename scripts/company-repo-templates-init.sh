#!/bin/bash
# company-repo-templates-init.sh — Heredoc templates for repo initialization
# Sourced by company-repo-templates.sh — do NOT run directly.

# ── Init: create full repo structure ────────────────────────────────
do_init() {
  local repo_dir="${1:?Uso: company-repo-templates.sh init <dir> <org_name> <admin_handle>}"
  local org_name="${2:?Falta org_name}"
  local admin_handle="${3:?Falta admin_handle}"

  # El checkout puede venir de un repo ajeno: ninguna ruta que vayamos a
  # escribir puede ser (ni pasar por) un enlace simbólico.
  require_safe_id "$admin_handle" || { log_error "admin_handle no válido"; return 1; }
  mkdir -p "$repo_dir"
  local rel
  for rel in README.md CHANGELOG.md CODEOWNERS directory.md .gitignore \
      company company/identity.md company/org-chart.md company/holidays.md company/conventions.md \
      company/identity company/org-chart company/holidays company/conventions company/rules \
      company/resources company/projects company/inbox .savia-index .savia-index/.gitkeep \
      .github .github/PULL_REQUEST_TEMPLATE.md pubkeys; do
    require_no_symlink "$repo_dir" "$rel" \
      || { log_error "Ruta con enlace simbólico en el repo, se rechaza: $rel"; return 1; }
  done

  # El repo debe existir antes de crear ramas huérfanas (ensure-orphan lo necesita)
  [ -d "$repo_dir/.git" ] || git -C "$repo_dir" init -q 2>/dev/null || { log_error "git init falló en $repo_dir"; return 1; }

  # Main branch structure only: company, pubkeys, .savia-index, .github, top-level files
  mkdir -p "$repo_dir"/{company/{identity,org-chart,holidays,conventions,rules,resources,projects,inbox},.savia-index,.github,pubkeys}

  # README.md
  cat > "$repo_dir/README.md" <<EOF
# ${org_name} — Company Savia

Shared knowledge repository for **${org_name}**, powered by [Company Savia](https://github.com/gonzalezpazmonica/pm-workspace).

## Structure

- \`company/\` — Org identity, rules, resources (protected by CODEOWNERS)
- \`users/{handle}/\` — Personal folders (self-service per member)
- \`company/inbox/\` — Company-wide announcements (persistent)

## Getting Started

1. Ask your admin for this repo URL
2. Run \`/company-repo connect\` in pm-workspace
3. Your personal folders are created automatically
EOF

  # CHANGELOG.md
  cat > "$repo_dir/CHANGELOG.md" <<EOF
# Changelog — ${org_name}

## [1.0.0] — $(date +%Y-%m-%d)
- Company Savia repository initialized by @${admin_handle}
EOF

  # CODEOWNERS
  cat > "$repo_dir/CODEOWNERS" <<EOF
# Company Savia — CODEOWNERS
# company/ is protected: only admins can modify
company/ @${admin_handle}
# Personal folders: each member owns their own
# users/{handle}/ @{handle}  (added on connect)
EOF

  # .github/PULL_REQUEST_TEMPLATE.md
  mkdir -p "$repo_dir/.github"
  cat > "$repo_dir/.github/PULL_REQUEST_TEMPLATE.md" <<'EOF'
## What changes
<!-- Brief description -->

## Why
<!-- Motivation -->

## Affected areas
- [ ] company/ (requires admin review)
- [ ] users/{my-handle}/ (personal folder)
- [ ] company/inbox/ (announcement)
EOF

  # directory.md — team directory
  cat > "$repo_dir/directory.md" <<EOF
# Team Directory — ${org_name}

| Handle | Name | Role | Status |
|--------|------|------|--------|
| @${admin_handle} | Admin | Admin | active |
EOF

  # .gitignore
  cat > "$repo_dir/.gitignore" <<'EOF'
# Index files (never commit, but .gitkeep tracked)
*.idx
# Private keys (never commit)
*.key
.env*
config.local/
*.secret
EOF

  # Company identity files
  cat > "$repo_dir/company/identity.md" <<EOF
# ${org_name}

- **Founded**: $(date +%Y)
- **Admin**: @${admin_handle}
- **Savia Version**: Company Savia v0.99.0
EOF

  cat > "$repo_dir/company/org-chart.md" <<EOF
# Org Chart — ${org_name}

## Teams
- Default Team: @${admin_handle} (admin)
EOF

  cat > "$repo_dir/company/holidays.md" <<EOF
# Holidays — ${org_name}

## $(date +%Y)
<!-- Add company holidays here -->
| Date | Description |
|------|-------------|
EOF

  cat > "$repo_dir/company/conventions.md" <<EOF
# Conventions — ${org_name}

## Communication
- Use @handle for addressing team members
- Company announcements go to \`company/inbox/\`
- Personal messages go to \`user/{handle}/inbox/\` on personal branch

## Encryption
- E2E encryption available (RSA-4096 + AES-256-CBC)
- Public keys stored in \`pubkeys/{handle}.pem\` on main branch
EOF

  # Create .savia-index/.gitkeep to track the directory
  mkdir -p "$repo_dir/.savia-index"
  echo "" > "$repo_dir/.savia-index/.gitkeep"

  log_ok "Repo structure created at $repo_dir"

  # Create exchange orphan branch for message routing
  if [ -f "$SCRIPTS_DIR/savia-branch.sh" ]; then
    bash "$SCRIPTS_DIR/savia-branch.sh" ensure-orphan "$repo_dir" exchange "init: exchange branch"
  fi
}
