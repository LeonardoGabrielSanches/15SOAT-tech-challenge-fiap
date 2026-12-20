# Próximos passos da infraestrutura na Azure

Atualizado em 20/12/2026. Lista do que falta para fechar a migração da AWS para a Azure e cobrir os itens obrigatórios da avaliação, com o contexto necessário para retomar. Como a infraestrutura funciona hoje está em [`infra/README.md`](infra/README.md) e as decisões, no [ADR 0011](docs/adr/0011-infraestrutura-na-azure-com-aks-e-gitops.md).

## Onde paramos

- O QA está no ar em <https://oficina-qa.eastus.cloudapp.azure.com>: API em `/api` (JWT do Keycloak), Swagger em `/swagger`, `/saude`, Keycloak em `/auth`, HTTPS do Let's Encrypt e redirect HTTP → HTTPS.
- GitOps ativo: o Argo CD acompanha a `main` com sync automático (`prune` + `selfHeal`) nas Applications `plataforma`, `keycloak` e `oficina`. O merge de um PR em `infra/k8s/**` é o deploy, inclusive o PR de deploy aberto pelo CD a cada push na `main` com mudança na API.
- O Job de migration (hook `Sync`, onda 1) roda as migrations e a carga de demonstração antes da API (onda 2). O banco tem os dados de demonstração e mais um conjunto de teste: serviço "Troca de óleo (teste QA)", "Cliente Teste QA" (`cliente.teste@exemplo.com`), veículo `QAT1E23` e OS `OS-2026-00001`.
- E-mail validado de ponta a ponta: abrir uma OS gera a notificação no Mailpit.

### Itens obrigatórios da avaliação

| Item | Situação |
|---|---|
| Imagens Docker e registro | prontos (ACR; o CD publica a imagem) |
| Manifestos Kubernetes | prontos (`infra/k8s`) |
| HPA | pronto (2 a 5 réplicas, CPU) |
| Terraform | pronto (`infra/terraform`) |
| Banco e migration | prontos (PostgreSQL Flexible Server + Job) |
| Pipeline CI/CD | pronto (CI nos PRs; CD publica a imagem e abre o PR de deploy) |

## Dívidas com contexto

### Interface web em `/`

A interface (`web/`, Next.js como BFF, ADR 0007) já tem `web/Dockerfile` e escuta na porta 3000.

1. **Imagem** `acroficinaqa.azurecr.io/oficina-web`, publicada por um pipeline próprio, nos moldes do `cd.yml` da API.
2. **Segredos** (Terraform + Key Vault): o client secret já existe (`keycloak-client-secret-web`); falta um `random_password` para o `AUTH_SECRET`. Uma identidade própria para a web (federated credential com `system:serviceaccount:<namespace>:<serviceaccount>`) e uma SecretProviderClass que gere `KEYCLOAK_CLIENT_SECRET` e `AUTH_SECRET`.
3. **Configuração** (ConfigMap gerado pelo Kustomize): `API_URL` (Service interno da API), `KEYCLOAK_URL_INTERNA` (`http://keycloak.keycloak.svc.cluster.local/auth/realms/oficina`), `KEYCLOAK_URL_PUBLICA` (`https://oficina-qa.eastus.cloudapp.azure.com/auth/realms/oficina`), `KEYCLOAK_CLIENT_ID=oficina-web` e `AUTH_URL` (URL pública). Referência: `git show f8a39d0:infra/k8s/web.yaml` e `git show f8a39d0:infra/k8s/kustomization.yaml`.
4. **Rotas**: `/` → web e **`/api/auth` → web**. O callback de login é `/api/auth/callback/keycloak`, mas `/api` vai para a API .NET; o Gateway escolhe o prefixo mais longo, então `/api/auth` precisa de uma regra própria apontando para a web.
5. **Argo CD**: uma pasta nova em `infra/k8s` e uma Application nova (bom momento para o app-of-apps).
6. **Capacidade**: o nó único está sem CPU reservável. A web provavelmente só cabe depois do segundo nó (o QA já tem 2 nós).

### App-of-apps

Hoje `infra/argocd/applications.yaml` é aplicado à mão. A ideia é mover cada Application para `infra/argocd/apps/` e criar uma Application "raiz" apontando para essa pasta. O bootstrap passa a ser só instalar o Argo CD e aplicar a raiz, uma vez por cluster. Manter as Applications **sem** o finalizer `resources-finalizer.argocd.argoproj.io`, para que apagar uma Application não apague os recursos dela.

## Dívidas conhecidas (fora dos itens obrigatórios)

- **Interface web em `/`** e **app-of-apps** do Argo CD: ver os detalhes abaixo.
- **PostgreSQL**: um usuário por aplicação (hoje API, migration e Keycloak usam o `pgadmin`), login sem senha via Workload Identity (aí o pod da API precisa do label `azure.workload.identity/use: "true"`) e rede privada.
- Um Key Vault por aplicação.
- Interface do Mailpit pública com senha (`MP_UI_AUTH`), se mais alguém precisar ver os e-mails.
- Ambiente de PROD: overlays do Kustomize (base + `qa/` + `prod/`) e o `prod.tfvars`, que existe mas não é usado.
- Envoy Gateway, cert-manager e Argo CD instalados à mão por Helm; poderiam passar para o Terraform (provider `helm`) ou para o próprio Argo CD.

## Lições que valem lembrar

- **ConfigMap com hash + hook `PreSync` travam**: o ConfigMap só é criado na fase Sync. Por isso o Job usa hook `Sync` com sync wave.
- **O Argo CD consulta o Git a cada ~3 minutos.** Para forçar: *Refresh* na interface ou `kubectl -n argocd annotate application <nome> argocd.argoproj.io/refresh=normal --overwrite`.
- **O `selfHeal` desfaz `kubectl apply`/`edit` em recursos das Applications**: toda mudança passa por PR.
- **O realm do Keycloak só é importado na primeira subida** (`IGNORE_EXISTING`). Mudanças em `keycloak/oficina-realm.json` depois disso não chegam ao Keycloak que já existe: usar o console ou a Admin API.
- **A CPU reservável é curta mesmo com 2 nós** (5 réplicas da API pedem 1000m). Antes de subir algo novo: `kubectl describe node | grep -A8 "Allocated resources"`.
- **Build local do Kustomize** (por causa do realm fora da pasta): `kubectl kustomize --load-restrictor LoadRestrictionsNone infra/k8s/<app>`. Para comparar com o cluster: `... | kubectl diff -f -`.
- **Terraform**: `export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)` antes do `plan`. Se aparecer `destroy`, `-/+` ou `must be replaced` em algo que já existe, parar e revisar.
