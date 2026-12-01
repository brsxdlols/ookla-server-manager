# Ookla Server Manager — Bruno Fontes Network Consulting

**Versão de desenvolvimento:** 5.0-beta.1 · **Status:** instalador consolidado ainda não homologado de ponta a ponta.

Automatizador independente para instalação limpa do OoklaServer em **Debian 12 / x86_64**, com Let's Encrypt, systemd, diagnóstico, backup e menu de gerenciamento.

## Instalação (somente VM nova, beta)

Baixe, confira a sintaxe, revise e execute como root:

```bash
curl -fsSLo /root/ookla-install.sh https://raw.githubusercontent.com/brsxdlols/ookla-server-manager/main/install.sh
bash -n /root/ookla-install.sh
less /root/ookla-install.sh
bash /root/ookla-install.sh
```

Comando compacto após revisar o código:

```bash
curl -fsSLo /tmp/ookla-install.sh https://raw.githubusercontent.com/brsxdlols/ookla-server-manager/main/install.sh && bash -n /tmp/ookla-install.sh && bash /tmp/ookla-install.sh
```

A referência `main` pode mudar. Prefira um commit fixo e SHA256 para instalações repetíveis, após a primeira homologação.

## Pré-requisitos

- Debian 12, arquitetura x86_64, servidor dedicado e **sem instalação anterior**.
- DNS A público correto, acesso à Internet e **TCP 80 público** encaminhado à VM para emissão HTTP-01.
- **TCP/UDP 5060 e 8080** acessíveis publicamente; roteamento IPv6/NDP correto caso utilizado.
- Abrir as regras de firewall/NAT no roteador manualmente. O instalador **não altera roteadores, interfaces, gateways ou firewall**.
- Informar domínio FQDN e e-mail válido para Let's Encrypt.

## Status da homologação — 01/12/2026

O procedimento **manual por etapas** foi validado em servidor Speedify Telecom (OoklaServer 2.11.5.2): instalação, HTTP-01, Certbot hook (dry-run e teste manual), systemd, TLS IPv4/IPv6, testador oficial Ookla, backup completo e rollback simulado em diretório isolado. O serviço não foi reiniciado durante os testes de backup e rollback isolado.

**Pendente:** rodar esta versão consolidada do `install.sh` em **outra VM nova**, testar renovação real futura e restaurar/atualizar/reinstalar/desinstalar em clone. Não usar no Speedify em produção para esse teste.

O instalador é conservador: não sobrescreve implantação existente. O menu não executa atualização, restauração de produção, reinstalação ou desinstalação enquanto não homologadas.

## Estrutura

- `install.sh` — instalação limpa interativa, SSL e systemd.
- `manager.sh` — gerenciador CLI.
- `backup.sh` — backup com SHA256, extração isolada e preservação do PID.
- `CHANGELOG.md` — histórico e limitações.

## Segurança

Backups e chaves SSL permanecem em `/root` com permissões restritas. **Nunca envie backups, chaves privadas, senhas ou arquivos de produção para este repositório público.** Este projeto não distribui o binário OoklaServer: o executável é obtido da fonte oficial e permanece sujeito aos termos de uso da Ookla. Não é um produto oficial da Ookla.
