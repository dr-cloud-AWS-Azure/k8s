# Grafana 접속 (Windows PowerShell)
#   Grafana 는 인터넷에 열지 않는다. AWS 점프 서버를 SSM 포트 포워딩으로 거쳐 들어간다
#   aws  : EKS 노드 IP:30300 (NodePort). 노드 IP 는 Auto Mode 가 노드를 바꾸면 달라져서 접속할 때 찾는다
#   azure: Azure 내부 로드밸런서 172.20.2.200:80 (Site-to-Site VPN 경유)
#
# 준비: AWS CLI v2, Session Manager plugin, aws configure (ap-northeast-2)
# 사용:
#   .\scripts\grafana.ps1 aws     →  http://localhost:3000  (AWS · DR 관측 대시보드)
#   .\scripts\grafana.ps1 azure   →  http://localhost:3001  (Azure 대시보드)
#   창을 연 채로 브라우저에서 접속한다. Ctrl+C 로 끝낸다. 두 곳을 같이 보려면 창을 두 개 연다
# 로그인: admin / Secrets Manager failover-dr/k8s/grafana-admin 의 admin-password
param(
  [ValidateSet('aws', 'azure')][string]$Site = 'aws',
  [int]$LocalPort = 0
)
$ErrorActionPreference = 'Stop'
$Region = 'ap-northeast-2'

$Jump = aws ec2 describe-instances --region $Region `
  --filters Name=tag:Name,Values=failover-dr-ec2-jump Name=instance-state-name,Values=running `
  --query 'Reservations[0].Instances[0].InstanceId' --output text
if (-not $Jump -or $Jump -eq 'None') { throw '점프 서버(failover-dr-ec2-jump)가 없거나 꺼져 있다' }

if ($Site -eq 'aws') {
  # Auto Mode 노드는 AWS 관리 인스턴스라 --include-managed-resources 가 없으면 목록에 나오지 않는다
  $Target = aws ec2 describe-instances --region $Region --include-managed-resources `
    --filters Name=tag:kubernetes.io/cluster/failover-dr-eks-main,Values=owned Name=instance-state-name,Values=running `
    --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text
  if (-not $Target -or $Target -eq 'None') { throw 'EKS 노드를 찾지 못했다' }
  $Port = 30300
  if (-not $LocalPort) { $LocalPort = 3000 }
} else {
  $Target = '172.20.2.200'
  $Port = 80
  if (-not $LocalPort) { $LocalPort = 3001 }
}

Write-Host "$Site Grafana → http://localhost:$LocalPort  (점프 서버 $Jump → ${Target}:$Port, Ctrl+C 로 종료)"
aws ssm start-session --region $Region --target $Jump `
  --document-name AWS-StartPortForwardingSessionToRemoteHost `
  --parameters "host=$Target,portNumber=$Port,localPortNumber=$LocalPort"
