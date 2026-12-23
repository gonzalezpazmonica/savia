#!/usr/bin/env bats

# Casos aislados para impedir que enlaces dentro de School saquen operaciones
# de la raíz. Todos los datos se crean dentro del sandbox de Bats.
# Suite independiente escrita por Codex sin ver las existentes.
# Ref: .claude/skills/savia-school/references/school-safety-config.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd -P)"
  SCHOOL_SCRIPT="${REPO_ROOT}/scripts/savia-school.sh"
  SECURITY_SCRIPT="${REPO_ROOT}/scripts/savia-school-security.sh"
  export SCHOOL_BASE="${BATS_TEST_TMPDIR}/base"
  export SCHOOL_EXPORT_DIR="${BATS_TEST_TMPDIR}/exports"
  export SCHOOL_KEY_FILE="${BATS_TEST_TMPDIR}/key"
  mkdir -p "${SCHOOL_BASE}/school-savia/classroom" \
    "${SCHOOL_BASE}/school-savia/teacher/evaluations" \
    "${SCHOOL_BASE}/school-savia/teacher/rubrics" \
    "${SCHOOL_BASE}/school-savia/templates" "${SCHOOL_BASE}/school-savia/shared"
  cat > "${SCHOOL_BASE}/school-savia/.school-config.md" <<'EOF'
teacher: synthetic-teacher
EOF
  printf '%064d\n' 0 > "${SCHOOL_KEY_FILE}"
  chmod 600 "${SCHOOL_KEY_FILE}"
}

@test "raíz School enlazada permite matrícula y proyecto normal" {
  local real_base="${BATS_TEST_TMPDIR}/real-base"
  mkdir -p "${real_base}"
  rm -rf "${SCHOOL_BASE}"
  ln -s "${real_base}" "${SCHOOL_BASE}"

  run bash "${SCHOOL_SCRIPT}" setup Escuela 2026 Matemáticas
  [ "$status" -eq 0 ]
  run bash "${SCHOOL_SCRIPT}" enroll alumna
  [ "$status" -eq 0 ]
  run bash "${SCHOOL_SCRIPT}" project-create alumna entrega
  [ "$status" -eq 0 ]
  [ -f "${real_base}/school-savia/classroom/alumna/projects/entrega/README.md" ]
  run bash "${SCHOOL_SCRIPT}" submit alumna entrega
  [ "$status" -eq 0 ]
  run bash "${SCHOOL_SCRIPT}" evaluate alumna entrega 8
  [ "$status" -eq 0 ]
  run bash "${SCHOOL_SCRIPT}" export alumna
  [ "$status" -eq 0 ]
  run bash "${SCHOOL_SCRIPT}" forget alumna
  [ "$status" -eq 0 ]
  [ ! -e "${real_base}/school-savia/classroom/alumna" ]
}

@test "matrícula rechaza alias classroom enlazado sin crear archivos externos" {
  local outside="${BATS_TEST_TMPDIR}/outside-alias"
  mkdir -p "${outside}"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/classroom/alumna"

  run bash "${SCHOOL_SCRIPT}" enroll alumna
  [ "$status" -ne 0 ]
  [ -z "$(find "${outside}" -mindepth 1 -print -quit)" ]
}

@test "crear proyecto rechaza directorio de estudiante enlazado" {
  local outside="${BATS_TEST_TMPDIR}/outside-student"
  mkdir -p "${outside}/projects" "${outside}/portfolio"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/classroom/alumna"

  run bash "${SCHOOL_SCRIPT}" project-create alumna p1
  [ "$status" -ne 0 ]
  [ ! -e "${outside}/projects/p1/README.md" ]
}

@test "entrega rechaza carpeta de proyecto enlazada sin crear .submitted externo" {
  local outside="${BATS_TEST_TMPDIR}/outside-project"
  mkdir -p "${SCHOOL_BASE}/school-savia/classroom/alumna/projects" "${outside}"
  touch "${SCHOOL_BASE}/school-savia/classroom/alumna/.student" 
  chmod 700 "${SCHOOL_BASE}/school-savia/classroom/alumna"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/classroom/alumna/projects/p1"

  run bash "${SCHOOL_SCRIPT}" submit alumna p1
  [ "$status" -ne 0 ]
  [ ! -e "${outside}/.submitted" ]
}

@test "evaluar rechaza carpeta de evaluaciones enlazada sin escribir fuera" {
  local outside="${BATS_TEST_TMPDIR}/outside-evaluations"
  mkdir -p "${SCHOOL_BASE}/school-savia/classroom/alumna" "${outside}"
  chmod 700 "${SCHOOL_BASE}/school-savia/classroom/alumna"
  rm -rf "${SCHOOL_BASE}/school-savia/teacher/evaluations"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/teacher/evaluations"

  run bash "${SCHOOL_SCRIPT}" evaluate alumna p1 8
  [ "$status" -ne 0 ]
  [ -z "$(find "${outside}" -mindepth 1 -print -quit)" ]
}

@test "auditar rechaza log enlazado sin anexar al destino externo" {
  local outside="${BATS_TEST_TMPDIR}/outside-audit.log"
  printf 'sentinel\n' > "${outside}"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/.audit.log"

  run bash "${SECURITY_SCRIPT}" audit-access alumna export
  [ "$status" -ne 0 ]
  [ "$(cat "${outside}")" = "sentinel" ]
}

@test "exportación normal queda dentro del directorio de exportación indicado" {
  mkdir -p "${SCHOOL_BASE}/school-savia/classroom/alumna"
  chmod 700 "${SCHOOL_BASE}/school-savia/classroom/alumna"
  touch "${SCHOOL_BASE}/school-savia/classroom/alumna/portfolio.md"

  run bash "${SCHOOL_SCRIPT}" export alumna
  [ "$status" -eq 0 ]
  [ -f "${SCHOOL_EXPORT_DIR}/gdpr-export-alumna-$(date +%Y%m%d).tar.gz" ]
}

@test "olvido rechaza alias enlazado y conserva el sentinel externo" {
  local outside="${BATS_TEST_TMPDIR}/outside-forget"
  mkdir -p "${outside}"
  printf 'keep\n' > "${outside}/sentinel"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/classroom/alumna"

  run bash "${SCHOOL_SCRIPT}" forget alumna
  [ "$status" -ne 0 ]
  [ -f "${outside}/sentinel" ]
}

@test "exportación rechaza carpeta de evaluaciones del alias enlazada sin leerla" {
  local outside="${BATS_TEST_TMPDIR}/outside-export-evaluations"
  mkdir -p "${SCHOOL_BASE}/school-savia/classroom/alumna" "${outside}"
  chmod 700 "${SCHOOL_BASE}/school-savia/classroom/alumna"
  printf 'private-synthetic-data\n' > "${outside}/secret.enc"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/teacher/evaluations/alumna"

  run bash "${SCHOOL_SCRIPT}" export alumna
  [ "$status" -ne 0 ]
  [ ! -e "${SCHOOL_EXPORT_DIR}/gdpr-export-alumna-$(date +%Y%m%d).tar.gz" ]
}

@test "matrícula rechaza alias enlazado a destino nonexistent sin crearlo" {
  local outside="${BATS_TEST_TMPDIR}/outside-missing"
  ln -s "${outside}" "${SCHOOL_BASE}/school-savia/classroom/alumna"

  run bash "${SCHOOL_SCRIPT}" enroll alumna
  [ "$status" -ne 0 ]
  [[ "$output" == *"Unsafe path"* ]]
  [ ! -e "${outside}" ]
}

@test "olvido con alias empty es rechazado y conserva classroom" {
  mkdir -p "${SCHOOL_BASE}/school-savia/classroom/alumna"

  run bash "${SCHOOL_SCRIPT}" forget ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid alias"* ]]
  [ -d "${SCHOOL_BASE}/school-savia/classroom/alumna" ]
}

@test "olvido de alumna nonexistent falla sin registrar un borrado" {
  run bash "${SCHOOL_SCRIPT}" forget nadie
  [ "$status" -ne 0 ]
  [[ "$output" == *"Student not found"* ]]
  [ ! -e "${SCHOOL_BASE}/school-savia/.audit.log" ]
}
