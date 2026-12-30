# Infraestrutura na Azure

Tudo o que sobe a Oficina na Azure fica aqui: o Terraform da infraestrutura, os manifestos Kustomize que o Argo CD aplica no cluster e o roteiro de carga k6. O ambiente de QA é permanente e atende por HTTPS em `https://oficina-qa.eastus.cloudapp.azure.com`. A justificativa das escolhas está no [ADR 0011](../docs/adr/0011-infraestrutura-na-azure-com-aks-e-gitops.md). Migrations e carga de demonstração rodam num Job, conforme o [ADR 0012](../docs/adr/0012-migrations-e-carga-de-demonstracao-em-job-de-uso-unico.md).

```
infra/
├── terraform/      recursos da Azure (azurerm): AKS, ACR, PostgreSQL, Key Vault, identidades
├── k8s/            manifestos Kustomize, uma pasta por Application do Argo CD
│   ├── plataforma/ Gateway (Envoy), issuers do cert-manager, redirect HTTP → HTTPS
│   ├── keycloak/   Keycloak, realm gerado de keycloak/oficina-realm.json, rota /auth
│   └── oficina/    API, HPA, Job de migration, Mailpit, rotas /api, /swagger, /openapi e /saude
├── argocd/         values da instalação do Argo CD e as Applications
└── carga/          roteiro k6 do teste de carga
```

## Como funciona

```
Internet ──▶ Envoy Gateway (IP público + rótulo DNS da Azure, HTTPS do Let's Encrypt)
               ├── /api, /swagger, /openapi, /saude ──▶ oficina-api (namespace oficina)
               └── /auth  ──▶ Keycloak      (namespace keycloak)
             HTTP (porta 80) ──▶ redirect 301 para HTTPS

oficina-api ──▶ PostgreSQL Flexible Server (firewall: só o IP de saída do AKS)
            ──▶ Keycloak pelo endereço interno (valida o JWT sem sair do cluster)
            ──▶ Mailpit (SMTP do QA)

Key Vault ──(Workload Identity + driver CSI)──▶ Secret do Kubernetes ──▶ envFrom no pod

GitHub (main) ◀──observa── Argo CD (no cluster) ──aplica──▶ infra/k8s/*
```

### Segredos

Nenhum segredo fica no Git. O Terraform gera as senhas (`random_password`) e grava no Key Vault. Cada aplicação tem uma identidade gerenciada ligada à sua ServiceAccount por uma federated credential (Workload Identity). A `SecretProviderClass` (driver CSI do Key Vault) lê os segredos com essa identidade e cria o Secret do Kubernetes que o pod recebe por `envFrom`. O pod precisa montar o volume CSI para o Secret ser criado.

O `subject` da federated credential precisa bater exatamente com `system:serviceaccount:<namespace>:<serviceaccount>`:

| Aplicação | Namespace | ServiceAccount | Identidade | Segredos no Key Vault |
|---|---|---|---|---|
| API | `oficina` | `api-oficina` | `id-api-oficina-qa` | `oficina-connection-string` |
| Keycloak | `keycloak` | `keycloak` | `id-keycloak-oficina-qa` | `keycloak-admin-password`, `keycloak-db-password`, `keycloak-client-secret-web` |

### GitOps: como uma mudança chega ao cluster

1. Um PR altera algo em `infra/k8s/**` e é mergeado na `main`.
2. O Argo CD consulta o repositório a cada ~3 minutos (ou na hora, pelo *Refresh* da interface), percebe a diferença e sincroniza a Application afetada.
3. Na `oficina`, a ordem é garantida por sync waves: primeiro ConfigMap, Services e afins (onda 0), depois o Job de migration (onda 1, o Argo espera terminar) e por último a API (onda 2).
4. Com `selfHeal`, mudanças feitas à mão no cluster são desfeitas. Com `prune`, apagar um YAML do Git apaga o recurso.

Os ConfigMaps são gerados pelo Kustomize com hash no nome: mudar uma configuração muda o nome, e o Deployment reinicia o pod sozinho.

## Recursos criados

### Terraform (`infra/terraform`)

Os nomes vêm de `oficina-<ambiente>` (por exemplo, `rg-oficina-qa`). Os valores por ambiente ficam em `qa.tfvars`.

| Recurso | Detalhes | Arquivo |
|---|---|---|
| Resource group | `rg-oficina-qa`, em `eastus` | `main.tf` |
| Azure Container Registry | `acroficinaqa`, SKU Basic; o AKS tem `AcrPull` | `acr.tf` |
| AKS | `aks-oficina-qa`, tier Free, 2 nós `Standard_D2s_v4`, Azure CNI overlay, emissor OIDC, Workload Identity e add-on do Key Vault com rotação de segredos | `aks.tf` |
| PostgreSQL Flexible Server | `psql-oficina-qa`, versão 18, `B_Standard_B1ms`, 32 GB, backup de 7 dias, em `canadacentral`; bancos `db-oficina-qa` e `keycloak`; firewall só para o IP de saída do AKS | `postgres.tf` |
| Key Vault | `kv-oficina-qa`, autorização por RBAC, sem purge protection (para permitir destruir e recriar) | `keyvault.tf` |
| Identidades | `id-api-oficina-qa` e `id-keycloak-oficina-qa`, com federated credential e `Key Vault Secrets User` | `user.tf` |
| Identidade do CD | `id-github-oficina-qa`, federated credential do GitHub (só a `main`) e papel `AcrPush` no ACR | `github.tf` |
| Senhas | `random_password` do PostgreSQL, do admin do Keycloak e do client secret da interface web | `postgres.tf`, `keycloak.tf` |

### Instalados por Helm (uma vez por cluster)

| Componente | Namespace | Versão |
|---|---|---|
| Envoy Gateway (`eg`) | `envoy-gateway-system` | `v1.10.0` |
| cert-manager | `cert-manager` | `v1.21.3` |
| Argo CD | `argocd` | chart `10.20.12` (Argo CD `v3.6.6`) |

### Applications do Argo CD (`infra/k8s`)

| Application | Conteúdo |
|---|---|
| `plataforma` | namespace `gateway`, GatewayClass `envoy`, EnvoyProxy (rótulo DNS `oficina-qa`), Gateway `main-gateway` (listeners HTTP e HTTPS), ClusterIssuers `letsencrypt` (CA real) e `letsencrypt-qa` (staging), rota `http-to-https` |
| `keycloak` | Keycloak 26.2 (`/auth`, management na porta 9000), ConfigMaps de configuração e do realm, ServiceAccount, SecretProviderClass |
| `oficina` | API (`/api`, `/swagger`, `/openapi`, `/saude`), HPA, Job `oficina-migrations`, Mailpit, ConfigMap de configuração, ServiceAccount, SecretProviderClass |

## Pré-requisitos

- Azure CLI logada (`az login`) numa assinatura onde você pode criar recursos e atribuir papéis.
- Terraform (testado com 1.17), `kubectl` e Helm (testado com 4.3).
- No Mac com Apple Silicon, imagens para o AKS precisam de `docker build --platform linux/amd64`.

## Passo a passo para criar o ambiente do zero

**1. Storage do state do Terraform** (uma vez; fica fora deste Terraform). O nome do Storage Account é global, então troque-o se for reproduzir em outra assinatura (e passe o novo nome com `-backend-config="storage_account_name=..."` no `init`):

```bash
az group create -n rg-terraform-state -l eastus
az storage account create -n terraformstateleosanches -g rg-terraform-state -l eastus --sku Standard_LRS --allow-blob-public-access false
az storage container create -n tfstate --account-name terraformstateleosanches --auth-mode login
az role assignment create --role "Storage Blob Data Contributor" --assignee "$(az ad signed-in-user show --query id -o tsv)" \
  --scope "$(az storage account show -n terraformstateleosanches -g rg-terraform-state --query id -o tsv)"
```

**2. Infraestrutura.** O `init` escolhe o arquivo de state e o `-var-file` escolhe os valores; os dois precisam ser do mesmo ambiente. Antes de qualquer `apply`, confira o `plan`:

```bash
cd infra/terraform
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
terraform init -reconfigure -backend-config="key=oficina-qa.tfstate"
terraform plan -var-file=qa.tfvars
terraform apply -var-file=qa.tfvars
```

**3. Acesso ao cluster:**

```bash
az aks get-credentials -g rg-oficina-qa -n aks-oficina-qa
```

**4. Componentes por Helm:**

```bash
helm install eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 \
  -n envoy-gateway-system --create-namespace
kubectl wait --timeout=5m -n envoy-gateway-system deployment/envoy-gateway --for=condition=Available

helm upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager --version v1.21.3 \
  -n cert-manager --create-namespace \
  --set crds.enabled=true --set config.gatewayAPI.enabled=true

helm repo add argo https://argoproj.github.io/argo-helm
helm upgrade --install argocd argo/argo-cd --version 10.20.12 \
  -n argocd --create-namespace -f infra/argocd/values.yaml
```

**5. IDs das identidades nos manifestos.** Os client IDs e o tenant mudam a cada ambiente recriado. Confira e, se mudaram, atualize as ServiceAccounts e as SecretProviderClasses de `infra/k8s/oficina` e `infra/k8s/keycloak` num PR:

```bash
terraform output api_oficina_client_id keycloak_client_id tenant_id kv_name
```

**6. Imagem da API no ACR** (só no primeiro bootstrap; depois quem publica é o [CD](#cd-pipeline-de-deploy)). A tag publicada precisa ser a mesma de `images:` em `infra/k8s/oficina/kustomization.yaml`:

```bash
az acr login -n acroficinaqa
docker build --platform linux/amd64 -t acroficinaqa.azurecr.io/oficina-api:1.0.0 .
docker push acroficinaqa.azurecr.io/oficina-api:1.0.0
```

**7. Applications do Argo CD.** A partir daqui, o Argo aplica tudo a partir da `main`:

```bash
kubectl apply -f infra/argocd/applications.yaml
kubectl get applications -n argocd
```

O certificado do Let's Encrypt é emitido sozinho em cerca de 1 minuto depois que o Gateway ganha o IP público.

## Endereços e acessos

| Serviço | Endereço | Acesso |
|---|---|---|
| API | `https://oficina-qa.eastus.cloudapp.azure.com/api` | JWT do Keycloak (usuários de demonstração no [README](../README.md#autenticação-e-usuários-de-demonstração)) |
| Keycloak | `https://oficina-qa.eastus.cloudapp.azure.com/auth/admin` | usuário `admin`, senha no Key Vault (abaixo) |
| Argo CD | `kubectl port-forward -n argocd svc/argocd-server 8080:443` → `https://localhost:8080` | usuário `admin`, senha no Secret `argocd-initial-admin-secret` (abaixo) |
| Mailpit | `kubectl port-forward -n oficina svc/mailpit 8025` → `http://localhost:8025` | sem senha (não é público) |
| Swagger | `https://oficina-qa.eastus.cloudapp.azure.com/swagger` | botão Authorize, pelo Keycloak (client `oficina-swagger`) |
| OpenAPI e `/saude` | `https://oficina-qa.eastus.cloudapp.azure.com/openapi/v1.json` e `/saude` | públicos |

```bash
# senha do admin do Keycloak
az keyvault secret show --vault-name kv-oficina-qa --name keycloak-admin-password --query value -o tsv
# senha do admin do Argo CD
kubectl get secret -n argocd argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
# token de teste (client público oficina-swagger, com password grant)
curl -s https://oficina-qa.eastus.cloudapp.azure.com/auth/realms/oficina/protocol/openid-connect/token \
  -d grant_type=password -d client_id=oficina-swagger -d username=gerente -d password=gerente123
```

## Custo: pausar e retomar

O control plane do AKS no tier Free não é cobrado. Enquanto o ambiente está ligado, cobram a VM do nó, o PostgreSQL, o IP público com o load balancer e o ACR. Confira os valores vigentes na calculadora de preços da Azure. Para parar a cobrança de computação sem perder nada:

```bash
az aks stop -g rg-oficina-qa -n aks-oficina-qa
az postgres flexible-server stop -g rg-oficina-qa -n psql-oficina-qa
# para voltar
az postgres flexible-server start -g rg-oficina-qa -n psql-oficina-qa
az aks start -g rg-oficina-qa -n aks-oficina-qa
```

Os e-mails do Mailpit ficam em memória e se perdem quando o cluster para.

## CD: pipeline de deploy

O workflow `.github/workflows/cd.yml` roda em todo push na `main` que mexe no código da API (`src/`, `tests/`, `Oficina.sln`, `Dockerfile`, propriedades de build). Mudanças em documentação, web, iOS ou `infra/` não o disparam. Etapas:

1. build e testes, com o gate de cobertura do CI;
2. login na Azure por OIDC (sem secret) e no ACR;
3. build e push da imagem com a tag curta do commit (7 caracteres);
4. troca da tag em `images:` de `infra/k8s/oficina/kustomization.yaml`, que vale para a API e para o Job de migration;
5. abertura ou atualização do PR de deploy, na branch fixa `deploy/api`: existe no máximo um PR aberto, sempre com a tag mais recente.

**O merge do PR de deploy é o deploy:** o Argo CD roda o Job de migration e depois o rollout da API. O pipeline não acessa o cluster nem o Terraform, e o scan de vulnerabilidades continua só nos PRs. O commit e o PR feitos com o token padrão do Actions não disparam outros workflows, então não há loop. Por isso nenhum check pode ser obrigatório na `main`: o PR de deploy travaria.

**Configuração única (à mão):**

```bash
terraform apply -var-file=qa.tfvars   # cria id-github-oficina-qa
terraform output github_actions_client_id tenant_id subscription_id
```

- No GitHub, em *Settings → Secrets and variables → Actions → Variables*: `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` e `AZURE_SUBSCRIPTION_ID`, com os valores acima. Nenhum secret.
- Em *Settings → Actions → General*, ligar "Allow GitHub Actions to create and approve pull requests".
- Se o ambiente for recriado, o client ID muda: atualize a variável.

## HPA e teste de carga

A API tem um HPA (`infra/k8s/oficina/hpa.yaml`) de 2 a 5 réplicas, só por CPU, com alvo de 70% do request (`200m`; limites de `1000m` e `512Mi`). A redução espera 60 segundos de estabilização; o aumento segue o padrão. O Deployment não declara `replicas`, para o Argo CD não brigar com o HPA. O segundo nó (`aks_node_count = 2`) dá espaço para 5 réplicas, um rollout e o Job de migration. Cada réplica abre no máximo 5 conexões com o PostgreSQL (`Maximum Pool Size=5` na connection string): o `B1ms` aceita 50, das quais 15 são reservadas, e o Keycloak usa o mesmo servidor.

O roteiro k6 está em [`carga/`](carga/README.md). Da sua máquina, contra o QA, com o HPA ao lado:

```bash
k6 run -e BASE_URL=https://oficina-qa.eastus.cloudapp.azure.com infra/carga/carga.js
kubectl get hpa -n oficina -w
```

## Situação atual e próximos passos

- [x] Terraform da infraestrutura (AKS, ACR, PostgreSQL, Key Vault, identidades)
- [x] HTTPS com Let's Encrypt e redirect HTTP → HTTPS
- [x] Keycloak com o realm `oficina`, segredos no Key Vault
- [x] API validando o JWT do Keycloak, Job de migrations e carga de demonstração
- [x] Notificações de status por e-mail (Mailpit)
- [x] GitOps com Argo CD (sync automático, `prune` e `selfHeal`)
- [x] CD: build, testes, imagem no ACR e PR de deploy com a tag nova
- [ ] Interface web em `/` (a rota do callback de login precisa de `PathPrefix: /api/auth`)
- [x] HPA da API (2 a 5 réplicas, CPU) com demonstração pelo k6
- [x] Swagger, OpenAPI e `/saude` com rota pública
- [ ] App-of-apps, para o Argo CD gerenciar as próprias Applications
