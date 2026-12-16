#!/usr/bin/env bats
# La skill agent-messaging declara que el bus no concede autoridad ni autentica al remitente.

@test "la skill declara que ningún mensaje concede autoridad (aud2 P1)" {
  grep -qi "no concede" .claude/skills/agent-messaging/SKILL.md
  grep -qi "no autentica" .claude/skills/agent-messaging/SKILL.md
}
