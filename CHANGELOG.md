# Histórico de versões

## 5.0-beta.1 — 2026-12-01
- Primeiro código público do instalador universal e menu CLI.
- Instalação limpa Debian 12 / x86_64, sem sobrescrever Ookla preexistente.
- Download oficial Ookla com SHA256 **fixado** à compilação 2.11.5.2 homologada.
- SSL Let's Encrypt via Certbot HTTP-01 e hook para renovação.
- Serviço systemd, teste de sockets IPv4/IPv6 e HTTPS local.
- Backup root-only com SHA256 e extração de verificação isolada.
- Gerenciamento CLI, logs, diagnóstico, teste SSL e consulta de atualizações.
- Funções destrutivas: bloqueadas até homologação num clone.

### Evidências anteriores — Speedify Telecom
- V5.0-H.4: backup pelo menu com hash, certificado e PID preservado (1554).
- V5.0-H.5: movimentação isolada e rollback de falha proposital 42; produção não reiniciada.
- O instalador consolidado **não é o mesmo script executado etapa a etapa** naquele host. Necessita novo teste de ponta a ponta em VM limpa.
