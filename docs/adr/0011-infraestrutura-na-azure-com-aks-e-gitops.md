# Infraestrutura na Azure com AKS, HTTPS e GitOps pelo Argo CD

A Oficina roda na Azure num cluster AKS criado por Terraform, com PostgreSQL gerenciado, Key Vault e registro de imagens próprio. A implantação segue GitOps: o Argo CD, de dentro do cluster, acompanha a `main` e aplica os manifestos Kustomize de `infra/k8s`, então o merge de um PR é o deploy. O ambiente de QA é permanente e atende por HTTPS em `https://oficina-qa.eastus.cloudapp.azure.com`.

As escolhas que sustentam esse desenho:

- **AKS no tier Free, com 2 nós `Standard_D2s_v4`.** O control plane do tier Free não é cobrado, então o custo fixo é o da VM. O `Standard_D2s_v5` não é permitido nesta assinatura em `eastus`. Quantidade e tamanho dos nós são variáveis do Terraform (`aks_node_count`, `aks_vm_size`), por ambiente.
- **Azure CNI em modo overlay.** Os pods recebem IPs de uma faixa própria, que não consome endereços da rede virtual, e não é preciso planejar subnets.
- **PostgreSQL Flexible Server em vez de StatefulSet.** O banco gerenciado dispensa operar volumes e backups dentro do cluster (retenção de 7 dias), e o mesmo servidor atende à API e ao Keycloak (bancos separados). Fica em `canadacentral` porque `eastus` e `eastus2` estão bloqueadas para PostgreSQL nesta assinatura. O firewall libera só o IP de saída do AKS, lido pelo Terraform do load balancer do próprio cluster.
- **Gateway API com Envoy Gateway em vez de Ingress.** A Gateway API é a sucessora do Ingress no Kubernetes: um único `Gateway` (um load balancer) e uma `HTTPRoute` por aplicação, cada uma no namespace da sua aplicação (`/api`, `/swagger`, `/openapi` e `/saude` para a API e `/auth` para o Keycloak).
- **HTTPS com Let's Encrypt, sem domínio próprio.** O rótulo DNS da Azure (`oficina-qa.eastus.cloudapp.azure.com`) dá um nome estável e gratuito ao IP público, e com ele o cert-manager emite e renova o certificado pelo desafio HTTP-01. HTTPS é necessário para o login OIDC do Keycloak e para cookies seguros. Todo HTTP recebe um redirect 301 para HTTPS; a porta 80 continua aberta só para a validação do certificado.
- **Segredos no Key Vault, lidos por Workload Identity.** O Terraform gera as senhas (`random_password`) e grava no Key Vault. Cada aplicação tem a própria identidade gerenciada, ligada à sua ServiceAccount por uma federated credential, sem senha. O driver CSI do Key Vault monta os segredos e cria o Secret do Kubernetes que o pod recebe por `envFrom`. Nenhum segredo fica no Git, e o `subscription_id` vem de `ARM_SUBSCRIPTION_ID`, porque o repositório é público.
- **GitOps com Argo CD (modelo pull).** O cluster puxa as mudanças do Git; o pipeline nunca recebe credenciais do cluster. Há uma Application por pasta de `infra/k8s` (`plataforma`, `keycloak`, `oficina`), com sync automático, `prune` e `selfHeal`.
- **Kustomize, uma pasta por aplicação.** Os ConfigMaps são gerados com hash no nome, então uma mudança de configuração reinicia o pod sozinha. O realm do Keycloak é gerado de `keycloak/oficina-realm.json`, o mesmo arquivo do docker-compose, e a tag da imagem da API fica num único lugar (`images:`).
- **Migrations antes da API, por sync waves.** O Job de migrations e carga de demonstração (ADR 0012) é um hook `Sync` na onda 1 e o Deployment da API fica na onda 2: o Argo só atualiza a API depois do Job terminar com sucesso. Não é `PreSync` porque o ConfigMap com hash só passa a existir na fase Sync.
- **CD publica a imagem e abre um PR; o merge é o deploy.** Um push na `main` com mudança no código da API roda build e testes, publica a imagem no ACR com a tag curta do commit e abre (ou atualiza) um único PR de deploy com a tag nova em `images:`. O merge humano dispara o Argo CD. O pipeline se autentica por OIDC com uma identidade que só tem `AcrPush` e só aceita a `main` deste repositório; nunca acessa o cluster. O PR existe porque a `main` é protegida e o Actions não faz push direto. O Terraform fica fora dos pipelines: toda mudança de infraestrutura é aplicada à mão.
- **HPA da API só por CPU, de 2 a 5 réplicas.** O .NET quase não devolve memória ao sistema depois de um pico; com memória no HPA, as réplicas não voltariam ao mínimo. A redução espera 60 segundos, para a volta caber num vídeo curto. O request da API é `200m`/`256Mi` (limites `1000m`/`512Mi`) para que 70% signifique carga real, e o Deployment não declara `replicas`, para o Argo CD e o HPA não brigarem.
- **Mailpit como SMTP do QA.** A API envia as Notificações de status (ADR 0010) ao Mailpit, que guarda os e-mails sem entregá-los. A interface dele não tem rota pública: o acesso é por `kubectl port-forward`, porque mostra dados de clientes.
- **Ambiente permanente, pausado quando não está em uso.** `az aks stop` e `az postgres flexible-server stop` param a cobrança de computação sem perder dados nem configuração.

## Considered Options

- **Manter a AWS com EKS sob demanda**: já estava implementada, com destroy toda madrugada. A equipe preferiu a Azure, e o ambiente permanente com pausa preserva os dados e o certificado entre as demonstrações.
- **Ingress (NGINX ou Traefik)**: funciona, mas é a API antiga. A Gateway API separa a infraestrutura compartilhada (o `Gateway`) das rotas de cada aplicação.
- **HTTP sem certificado**: mais simples, mas o login OIDC e os cookies de sessão ficariam em texto claro.
- **Pipeline aplicando com `kubectl` (modelo push)**: dispensa o Argo CD, mas exige guardar credenciais do cluster no GitHub.
- **Secrets do Kubernetes gerados pelo Kustomize a partir de arquivos locais**: dispensa o Key Vault, mas os valores passam pela máquina de quem implanta e não há rotação.
- **Charts Helm próprios**: mais flexíveis, mas exigem template para algo que hoje é YAML puro com poucos valores por ambiente.

## Consequences

- O ambiente cobra enquanto está ligado (VM do AKS, PostgreSQL, IP público e load balancer, ACR). Para pausar, ver `infra/README.md`.
- Com 1 nó, quase toda a CPU reservável já estava com os componentes do AKS, então o QA tem 2 nós para caber 5 réplicas da API, um rollout e o Job de migration. A VM dobra de custo, mas só enquanto o ambiente está ligado.
- O PostgreSQL tem endpoint público, protegido pelo firewall e por TLS obrigatório. Rede privada, um usuário por aplicação e login sem senha via Workload Identity ficam como evolução.
- O Argo CD, o Envoy Gateway e o cert-manager são instalados por Helm, à mão, uma vez por cluster. O mesmo vale para o `infra/argocd/applications.yaml`. O padrão app-of-apps é a evolução para que o Argo gerencie as próprias Applications.
- Os client IDs das identidades e o tenant aparecem nos manifestos. Eles não dão acesso: a federated credential só aceita tokens do emissor OIDC deste cluster para a ServiceAccount configurada. Se o ambiente for recriado, os IDs mudam e os manifestos precisam ser atualizados com `terraform output`.
- As senhas geradas ficam no state do Terraform, num Storage Account com autenticação pelo Microsoft Entra ID.

---

Esta versão substituiu a decisão anterior (AWS com EKS sob demanda e destroy automático), que está no histórico do repositório no commit `f8a39d0`.
