# k8s

Argo CD 가 동기화하는 매니페스트 저장소. Azure(AKS, site: azure)와 AWS(EKS, site: aws) 의 Argo CD 가 각자 자기 경로를 본다. 두 클러스터 모두 한국(Azure 한국 중부, AWS 서울)에 있어 사이트는 클라우드 이름으로 구분한다.

## 1. 구조

```text
k8s/
├── .github/
│   ├── CODEOWNERS
│   └── workflows/
│       └── k8s.check.yml             helm lint · template + kubeconform
├── argocd/                           Application 정의 (root Application 이 동기화)
│   ├── azure/                        AKS 의 root 가 보는 경로 (petclinic-prod · petclinic-dev)
│   └── aws/                          EKS 의 root 가 보는 경로 (petclinic-prod · addon-storageclass-aws)
├── addon/                            클러스터 add-on (External Secrets, Prometheus · Grafana 등)
│   ├── external-secrets/{azure,aws}/  ClusterSecretStore (azurekv: Key Vault · aws: Secrets Manager). 본체는 Helm 차트를 Application 이 직접 설치
│   ├── nodepool-azure/               AKS 시스템 파드용 2코어 NodePool (기본 풀은 4코어)
│   └── storageclass-aws/             EKS 기본 StorageClass ebs (gp3 · 암호화). AKS 는 기본 managed-csi 를 쓴다
├── scripts/
│   └── grafana.ps1                   Grafana 접속 (점프 서버 SSM 포트 포워딩, 인터넷에 열지 않는다)
└── apps/
    └── petclinic/                    Helm 차트 (web · was: Deployment · Service · ConfigMap · PDB, Gateway API)
        ├── Chart.yaml
        ├── values.yaml               공통 기본값
        ├── values-azure-prod.yaml    ns prod-petclinic · ACR 이미지
        ├── values-azure-dev.yaml     ns dev-petclinic  · ACR 이미지
        ├── values-aws-prod.yaml      ns prod           · ECR 이미지 · 평상시 replicas 0 · ALB 없음 (Pilot Light)
        └── templates/
```

Argo CD 자체와 root Application 은 infra `bootstrap-argocd/{azure,aws}` 가 Terraform `helm_release` 로 설치한다(차트 argo/argo-cd, argo/argocd-apps). 그 뒤 Application · add-on 추가는 모두 이 저장소의 Git 변경으로 한다.

차트 구성은 gallery-eks 의 `k8s/apps/gallery` 매니페스트(Actuator probe, RollingUpdate, PDB, Gateway API 등)를 옮긴 것이다. DB 는 클러스터 밖(Azure MySQL · RDS)이라 넣지 않았다. root Application 은 `*.disabled.yaml` 로 끝나는 Application 을 동기화하지 않으므로, 잠시 멈출 Application 은 파일 이름을 바꾼다.

앱은 Kustomize 대신 Helm 차트 하나를 사이트마다 다른 values 파일로 배포한다. Application 의 `source.helm.valueFiles` 에 `values-<site>.yaml` 을 넣으면 `values.yaml` 위에 얹힌다. 로컬에서 결과를 보려면:

```bash
helm template petclinic apps/petclinic -f apps/petclinic/values-azure-prod.yaml
```

Grafana 는 인터넷에 열지 않는다. infra 의 점프 서버(failover-dr-ec2-jump)를 SSM 포트 포워딩으로 거쳐 들어간다. AWS CLI v2 와 Session Manager plugin 이 있는 Windows PC 에서:

```powershell
.\scripts\grafana.ps1 aws     # http://localhost:3000  EKS (AWS · DR 관측 대시보드), 노드 IP:30300
.\scripts\grafana.ps1 azure   # http://localhost:3001  AKS (Azure 대시보드), 내부 LB 172.20.2.200:80
```

## 2. 파이프라인

```text
feat/<작업> ──push──▶ dev ──PR──▶ main ──▶ Argo CD (azure · aws) 가 main 동기화
   k8s check          k8s check   k8s check
                      ▲           (누구나 병합)
                      │
      app 저장소 bump-k8s 가 이미지 태그 커밋
```

| 이벤트 | 하는 일 |
|---|---|
| `feat/**` · `dev` push, PR(→dev, →main) | 차트마다 `helm lint` · 사이트 values 별 `helm template` → `kubeconform` 스키마 검사 |
| main 병합 | (워크플로 없음) Argo CD 가 자동 동기화 |

- push 방식 CD 가 없으므로 CI 에 클러스터 자격 증명이 없다.
- 예외: `dev-petclinic`(Application `petclinic-dev`)은 **dev** 브랜치를 따라간다. dev 에 들어온 변경은 main 병합 전에 dev 네임스페이스에서 먼저 확인한다.
- app 저장소가 main 에 병합되면 `bump-k8s` 가 `values-<site>.yaml` 의 `web.image.tag` · `was.image.tag` 를 바꿔 **dev** 에 커밋한다. 배포는 이 저장소의 dev → main PR 이 병합되어야 일어난다.

## 3. GitHub 설정

Ruleset (infra 와 같은 구조):

| 브랜치 | 규칙 |
|---|---|
| `main` | PR 필수 · 승인 없음(팀원 누구나 병합) · 필수 체크(`validate`) · force push · 삭제 금지 |
| `dev` | force push · 삭제 금지 (바로 push 가능) |

- app 저장소의 bump-k8s 가 쓰는 GitHub App 을 이 저장소에 설치한다(Contents: Read and write). bump-k8s 는 dev 에 바로 커밋한다. dev 에 PR 필수 규칙을 다시 켜면 이 App 을 dev ruleset 의 bypass 에 추가해야 한다.

## 4. 작업 흐름 (팀원용)

```bash
git fetch origin
git switch -c feat/<작업> origin/dev
# 작업 · 커밋
git fetch origin
git rebase origin/dev
git push origin HEAD:dev
```

1. dev 에 push 하면 `petclinic-dev` 가 dev 네임스페이스에 바로 반영된다
2. GitHub 에서 **base: `main` ← compare: `dev`** 로 PR 을 연다 (`gh pr create --base main --head dev`). 이미 열려 있으면 커밋이 자동으로 붙는다
3. `validate` 가 성공하면 **Merge** 한다 → Argo CD 가 운영에 반영한다

- `git push origin HEAD:dev` 는 지금 브랜치를 원격 dev 로 올린다. 로컬 브랜치 이름과 달라 콜론이 필요하다. 콜론이 싫으면 로컬 `dev` 에서 작업하고 `git push origin dev`
- push 가 `rejected (non-fast-forward)` 로 거절되면 `git fetch origin && git rebase origin/dev` 후 다시 push 한다. dev · main 은 force push 가 막혀 있다
- 미리 검사를 확인하고 싶으면 작업 브랜치를 push 하고 `feat → dev` PR 을 열어도 된다(필수 아님)
