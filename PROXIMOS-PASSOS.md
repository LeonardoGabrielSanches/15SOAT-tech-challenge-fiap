# Próximos passos da infraestrutura na Azure

Atualizado em 20/12/2026. Lista do que falta para fechar a migração da AWS para a Azure e cobrir os itens obrigatórios da avaliação, com o contexto necessário para retomar. Como a infraestrutura funciona hoje está em [`infra/README.md`](infra/README.md) e as decisões, no [ADR 0011](docs/adr/0011-infraestrutura-na-azure-com-aks-e-gitops.md).

## Onde paramos

- O QA está no ar em <https://oficina-qa.eastus.cloudapp.azure.com>: API em `/api` (JWT do Keycloak), Keycloak em `/auth`, HTTPS do Let's Encrypt e redirect HTTP → HTTPS.
- GitOps ativo: o Argo CD acompanha a `main` com sync automático (`prune` + `selfHeal`) nas Applications `plataforma`, `keycloak` e `oficina`. O merge de um PR em `infra/k8s/**` é o deploy.
- O Job de migration (hook `Sync`, onda 1) roda as migrations e a carga de demonstração antes da API (onda 2). O banco tem os dados de demonstração e mais um conjunto de teste: serviço "Troca de óleo (teste QA)", "Cliente Teste QA" (`cliente.teste@exemplo.com`), veículo `QAT1E23` e OS `OS-2026-00001`.
- E-mail validado de ponta a ponta: abrir uma OS gera a notificação no Mailpit.

### Itens obrigatórios da avaliação

| Item | Situação |
|---|---|
| Imagens Docker e registro | ACR pronto; o push ainda é manual (falta o pipeline) |
| Manifestos Kubernetes | prontos (`infra/k8s`) |
| HPA | **falta** |
| Terraform | pronto (`infra/terraform`) |
| Banco e migration | prontos (PostgreSQL Flexible Server + Job) |
| Pipeline CI/CD | **falta o CD** (o CI de build, testes e vulnerabilidades roda nos PRs) |

## Pendências, na ordem sugerida

### 1. Pipeline de CD (obrigatório)

No modelo GitOps, o pipeline **não acessa o cluster**: ele publica a imagem e atualiza a tag no Git, e o Argo CD implanta.

1. **Terraform**: uma identidade para o GitHub Actions (por exemplo, `id-github-oficina-qa`) com federated credential do GitHub (`issuer = https://token.actions.githubusercontent.com`, `subject = repo:LeonardoGabrielSanches/15SOAT-tech-challenge-fiap:ref:refs/heads/main`, `audience = api://AzureADTokenExchange`) e o papel `AcrPush` no ACR. Sem client secret: é o mesmo esquema de Workload Identity das aplicações.
2. **GitHub**: variáveis do repositório `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` e `AZURE_SUBSCRIPTION_ID` (vindas de `terraform output`).
3. **Workflow** `cd.yml`, em push na `main` que mexa em `src/**`, `Dockerfile` ou `web/**`:
   - `azure/login` por OIDC (`permissions: id-token: write`);
   - `az acr login -n acroficinaqa`, build e push da imagem com a tag do commit (`${GITHUB_SHA::7}`);
   - `kustomize edit set image oficina-api=acroficinaqa.azurecr.io/oficina-api:<tag>` em `infra/k8s/oficina` e commit na `main` (`permissions: contents: write`).
4. **A decidir**:
   - Se a `main` tiver proteção de branch, o commit direto do bot falha. Nesse caso o workflow abre um PR com a tag nova.
   - O commit da tag mexe em `infra/**`: o filtro de `paths` precisa ignorar esse caminho para não disparar o próprio workflow.
   - Se o Terraform entra no pipeline (por exemplo, `plan` nos PRs que mexem em `infra/terraform`). O pipeline da AWS fazia `apply`.
   - O ACR Basic não tem política de retenção: as imagens antigas se acumulam e precisam ser limpas de vez em quando.

Referência: o `cd.yml` da AWS está no commit `f8a39d0` (`git show f8a39d0:.github/workflows/cd.yml`).

### 2. Interface web em `/`

A interface (`web/`, Next.js como BFF, ADR 0007) já tem `web/Dockerfile` e escuta na porta 3000.

1. **Imagem** `acroficinaqa.azurecr.io/oficina-web`, publicada pelo mesmo pipeline (ou à mão até lá, com `--platform linux/amd64`).
2. **Segredos** (Terraform + Key Vault): o client secret já existe (`keycloak-client-secret-web`); falta um `random_password` para o `AUTH_SECRET`. Uma identidade própria para a web (federated credential com `system:serviceaccount:<namespace>:<serviceaccount>`) e uma SecretProviderClass que gere `KEYCLOAK_CLIENT_SECRET` e `AUTH_SECRET`.
3. **Configuração** (ConfigMap gerado pelo Kustomize): `API_URL` (Service interno da API), `KEYCLOAK_URL_INTERNA` (`http://keycloak.keycloak.svc.cluster.local/auth/realms/oficina`), `KEYCLOAK_URL_PUBLICA` (`https://oficina-qa.eastus.cloudapp.azure.com/auth/realms/oficina`), `KEYCLOAK_CLIENT_ID=oficina-web` e `AUTH_URL` (URL pública). Referência: `git show f8a39d0:infra/k8s/web.yaml` e `git show f8a39d0:infra/k8s/kustomization.yaml`.
4. **Rotas**: `/` → web e **`/api/auth` → web**. O callback de login é `/api/auth/callback/keycloak`, mas `/api` vai para a API .NET; o Gateway escolhe o prefixo mais longo, então `/api/auth` precisa de uma regra própria apontando para a web.
5. **Argo CD**: uma pasta nova em `infra/k8s` e uma Application nova (bom momento para o app-of-apps, item 5).
6. **Capacidade**: o nó único está sem CPU reservável. A web provavelmente só cabe depois do segundo nó (item 3).

### 3. HPA e teste de carga (obrigatório)

1. **Segundo nó**: `aks_node_count = 2` em `infra/terraform/qa.tfvars`. Conferir no `plan` que é só um scale do node pool (sem `must be replaced`). O custo da VM dobra.
2. **HPA da API**: na AWS era de 2 a 5 réplicas, com CPU a 70% e memória a 80% (`git show f8a39d0:infra/k8s/api.yaml`). A porcentagem é sobre o **request**: com `cpu: 100m`, o HPA escala muito cedo, então vale rever o request da API junto.
3. **Cuidado com o Argo CD**: com `selfHeal`, se o Deployment da API tiver `replicas:` no Git, o Argo e o HPA brigam pelo número de réplicas. Tirar o campo `replicas` do Deployment quando o HPA entrar.
4. **Carga**: `k6 run -e BASE_URL=https://oficina-qa.eastus.cloudapp.azure.com infra/carga/carga.js`, acompanhando com `kubectl get hpa -n oficina -w`.

### 4. Swagger e `/saude` com rota pública

Hoje os dois só abrem por `kubectl port-forward`. Basta acrescentar regras `PathPrefix` para `/swagger`, `/openapi` e `/saude` na rota `api-oficina` (`infra/k8s/oficina/rota.yaml`). O client `oficina-swagger` do realm já aceita o redirect `${URL_PUBLICA_API}/swagger/oauth2-redirect.html`.

### 5. App-of-apps

Hoje `infra/argocd/applications.yaml` é aplicado à mão. A ideia é mover cada Application para `infra/argocd/apps/` e criar uma Application "raiz" apontando para essa pasta. O bootstrap passa a ser só instalar o Argo CD e aplicar a raiz, uma vez por cluster. Manter as Applications **sem** o finalizer `resources-finalizer.argocd.argoproj.io`, para que apagar uma Application não apague os recursos dela.

### 6. Roteiro do vídeo

Depois do pipeline e do HPA, escrever o roteiro em `infra/README.md`, como havia na AWS, cobrindo os itens obrigatórios: push na `main` e o pipeline rodando, imagem no ACR, Argo CD sincronizando (Job de migration e rollout), `kubectl get pods,svc,hpa`, uso do sistema (login, OS, Swagger, `/saude`), e-mail no Mailpit e o HPA escalando durante a carga do k6.

## Dívidas conhecidas (fora dos itens obrigatórios)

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
- **O nó está no limite de CPU reservável.** Antes de subir algo novo: `kubectl describe node | grep -A8 "Allocated resources"`.
- **Build local do Kustomize** (por causa do realm fora da pasta): `kubectl kustomize --load-restrictor LoadRestrictionsNone infra/k8s/<app>`. Para comparar com o cluster: `... | kubectl diff -f -`.
- **Terraform**: `export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)` antes do `plan`. Se aparecer `destroy`, `-/+` ou `must be replaced` em algo que já existe, parar e revisar.
