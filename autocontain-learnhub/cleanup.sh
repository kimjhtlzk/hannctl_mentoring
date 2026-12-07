#!/usr/bin/env bash
# LearnHub(AutoContain) 실습 리소스 전체 삭제 스크립트
# 사용법: AWS CloudShell 에서  bash cleanup.sh
# 하는 일: 대응 자동화가 스택 밖에서 만든 리소스(격리 인스턴스 · 스냅샷 · 분석용 볼륨 · 권한 회수 정책 · 증거 파일) 정리
#          → CloudFormation 스택 삭제 → 태그(hannctl:scenario=autocontain)로 남은 리소스가 없는지 확인
set -uo pipefail
export AWS_REGION=ap-northeast-2 AWS_DEFAULT_REGION=ap-northeast-2 AWS_PAGER=""
STACK=hannctl-autocontain
TAG="Name=tag:hannctl:scenario,Values=autocontain"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
DATA=hannctl-ac-data-$ACCOUNT
EVIDENCE=hannctl-ac-evidence-$ACCOUNT

step() { echo; echo "━━━ [$1] $2"; }

# ----------------------------------------------------------------------------
step 1/7 "진행 중인 대응 워크플로 중지"
SFN=$(aws stepfunctions list-state-machines --query "stateMachines[?name=='hannctl-ac-response'].stateMachineArn" --output text)
n=0
if [ -n "$SFN" ]; then
  for e in $(aws stepfunctions list-executions --state-machine-arn "$SFN" --status-filter RUNNING --query 'executions[].executionArn' --output text); do
    aws stepfunctions stop-execution --execution-arn "$e" >/dev/null && n=$((n+1))
  done
fi
echo "  중지한 실행: ${n}건"
aws ssm delete-parameter --name /hannctl/autocontain/approval 2>/dev/null && echo "  승인 대기 파라미터 삭제" || true

# ----------------------------------------------------------------------------
step 2/7 "분석용 볼륨 분리 · 삭제, 격리된 인스턴스 종료"
for v in $(aws ec2 describe-volumes --filters "$TAG" "Name=tag-key,Values=hannctl:incident" --query 'Volumes[].VolumeId' --output text); do
  aws ec2 detach-volume --volume-id "$v" --force >/dev/null 2>&1 && aws ec2 wait volume-available --volume-ids "$v"
  aws ec2 delete-volume --volume-id "$v" && echo "  볼륨 삭제: $v"
done
ISO=$(aws ec2 describe-instances --filters "$TAG" "Name=tag-key,Values=hannctl:incident" \
        "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'Reservations[].Instances[].InstanceId' --output text)
if [ -n "$ISO" ]; then
  aws ec2 terminate-instances --instance-ids $ISO >/dev/null && echo "  격리 인스턴스 종료: $ISO"
  aws ec2 wait instance-terminated --instance-ids $ISO
else
  echo "  격리 인스턴스 없음"
fi

# ----------------------------------------------------------------------------
step 3/7 "권한 회수 정책 · 증거 스냅샷 삭제"
for p in $(aws iam list-role-policies --role-name hannctl-ac-web-role --query "PolicyNames[?starts_with(@,'hannctl-ac-revoke-')]" --output text 2>/dev/null); do
  aws iam delete-role-policy --role-name hannctl-ac-web-role --policy-name "$p" && echo "  정책 삭제: $p"
done
for s in $(aws ec2 describe-snapshots --owner-ids self --filters "$TAG" --query 'Snapshots[].SnapshotId' --output text); do
  aws ec2 delete-snapshot --snapshot-id "$s" && echo "  스냅샷 삭제: $s"
done

# ----------------------------------------------------------------------------
step 4/7 "버킷 비우기 (증거 보관소는 거버넌스 보존을 해제하며 삭제)"
empty_bucket() { # 버킷 이름, 추가 옵션
  local b=$1; shift
  aws s3api head-bucket --bucket "$b" >/dev/null 2>&1 || { echo "  $b 없음"; return; }
  local cnt=0
  while true; do
    items=$(aws s3api list-object-versions --bucket "$b" --max-items 500 --output json \
              --query '{v: Versions[].{Key:Key,VersionId:VersionId}, d: DeleteMarkers[].{Key:Key,VersionId:VersionId}}')
    objs=$(echo "$items" | jq -c '[(.v // [])[], (.d // [])[]]')
    [ "$(echo "$objs" | jq length)" = 0 ] && break
    for o in $(echo "$objs" | jq -r '.[] | @base64'); do
      k=$(echo "$o" | base64 -d | jq -r .Key); vid=$(echo "$o" | base64 -d | jq -r .VersionId)
      aws s3api delete-object --bucket "$b" --key "$k" --version-id "$vid" "$@" >/dev/null && cnt=$((cnt+1))
    done
  done
  echo "  $b: ${cnt}개 삭제"
}
empty_bucket "$DATA"
empty_bucket "$EVIDENCE" --bypass-governance-retention

# ----------------------------------------------------------------------------
step 5/7 "CloudFormation 스택 삭제 (약 5~10분, 끝날 때까지 기다린다)"
delete_stack() {
  aws cloudformation delete-stack --stack-name "$STACK" 2>/dev/null
  local t0=$SECONDS st
  while true; do
    st=$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo DELETED)
    case "$st" in
      DELETED|DELETE_COMPLETE) echo "  [$(( (SECONDS-t0)/60 ))분] 스택 삭제 완료"; return 0 ;;
      DELETE_FAILED)           echo "  [$(( (SECONDS-t0)/60 ))분] 삭제 실패"; return 1 ;;
      *)                       echo "  [$(( (SECONDS-t0)/60 ))분] $st …"; sleep 30 ;;
    esac
  done
}
if ! delete_stack; then
  echo "  삭제를 막는 리소스:"
  aws cloudformation describe-stack-events --stack-name "$STACK" \
    --query "StackEvents[?ResourceStatus=='DELETE_FAILED'].[LogicalResourceId,ResourceStatusReason]" --output text | head -5
  echo "  다시 삭제합니다."
  delete_stack || { echo "  두 번째 삭제도 실패했습니다. CloudFormation 콘솔의 '이벤트' 탭에서 원인을 확인하세요."; exit 1; }
fi

# ----------------------------------------------------------------------------
step 6/7 "CloudShell 의 실습 파일 정리"
rm -f ~/autocontain.env ~/svc.log /tmp/students.csv && echo "  ~/autocontain.env, ~/svc.log 삭제"

# ----------------------------------------------------------------------------
step 7/7 "남은 리소스 확인"
left=0
chk() { printf '  %3s개  %s\n' "$2" "$1"; [ "$2" = "0" ] || left=1; }
chk "EC2 인스턴스"        "$(aws ec2 describe-instances --filters "$TAG" "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'length(Reservations[].Instances[])' --output text)"
chk "EBS 볼륨"            "$(aws ec2 describe-volumes --filters "$TAG" "Name=status,Values=creating,available,in-use,error" --query 'length(Volumes)' --output text)"
chk "EBS 스냅샷"          "$(aws ec2 describe-snapshots --owner-ids self --filters "$TAG" --query 'length(Snapshots)' --output text)"
chk "로드밸런서(ALB)"     "$(aws elbv2 describe-load-balancers --query "length(LoadBalancers[?LoadBalancerName=='hannctl-ac-alb'])" --output text)"
chk "NAT 게이트웨이"      "$(aws ec2 describe-nat-gateways --filter "Name=tag:Name,Values=hannctl-ac-nat" "Name=state,Values=pending,available,deleting" --query 'length(NatGateways)' --output text)"
chk "탄력적 IP"           "$(aws ec2 describe-addresses --filters "Name=tag:Name,Values=hannctl-ac-nat-eip" --query 'length(Addresses)' --output text)"
chk "VPC 엔드포인트"      "$(aws ec2 describe-vpc-endpoints --filters "$TAG" "Name=vpc-endpoint-state,Values=pendingAcceptance,pending,available,deleting" --query 'length(VpcEndpoints)' --output text)"
chk "VPC"                 "$(aws ec2 describe-vpcs --filters "Name=tag:Name,Values=hannctl-ac-vpc" --query 'length(Vpcs)' --output text)"
chk "S3 버킷"             "$(aws s3api list-buckets --query "length(Buckets[?starts_with(Name,'hannctl-ac-')])" --output text)"
chk "Lambda 함수"         "$(aws lambda list-functions --query "length(Functions[?starts_with(FunctionName,'hannctl-ac-')])" --output text)"
chk "Step Functions"      "$(aws stepfunctions list-state-machines --query "length(stateMachines[?starts_with(name,'hannctl-ac-')])" --output text)"
chk "로그 그룹"           "$(( $(aws logs describe-log-groups --log-group-name-prefix /hannctl/autocontain --query 'length(logGroups)' --output text) + $(aws logs describe-log-groups --log-group-name-prefix /aws/lambda/hannctl-ac- --query 'length(logGroups)' --output text) ))"
chk "DNS 질의 로그 설정"  "$(aws route53resolver list-resolver-query-log-configs --query "length(ResolverQueryLogConfigs[?starts_with(Name,'hannctl-ac-')])" --output text)"
chk "DNS Firewall"        "$(( $(aws route53resolver list-firewall-rule-groups --query "length(FirewallRuleGroups[?starts_with(Name,'hannctl-ac-')])" --output text) + $(aws route53resolver list-firewall-domain-lists --query "length(FirewallDomainLists[?starts_with(Name,'hannctl-ac-')])" --output text) ))"
chk "GuardDuty(실습용)"   "$(n=0; for d in $(aws guardduty list-detectors --query 'DetectorIds' --output text); do [ "$(aws guardduty get-detector --detector-id $d --query 'Tags."hannctl:scenario"' --output text)" = autocontain ] && n=$((n+1)); done; echo $n)"
chk "IAM 역할"            "$(aws iam list-roles --query "length(Roles[?starts_with(RoleName,'hannctl-ac-')])" --output text)"
chk "경보 · 대시보드"     "$(( $(aws cloudwatch describe-alarms --alarm-name-prefix hannctl-ac- --query 'length(MetricAlarms)' --output text) + $(aws cloudwatch list-dashboards --dashboard-name-prefix hannctl-ac- --query 'length(DashboardEntries)' --output text) ))"
chk "SNS 주제"            "$(aws sns list-topics --query "length(Topics[?ends_with(TopicArn,':hannctl-ac-alerts')])" --output text)"
chk "SSM 문서 · 파라미터" "$(( $(aws ssm list-documents --filters Key=Owner,Values=Self Key=Name,Values=hannctl-ac- --query 'length(DocumentIdentifiers)' --output text) + $(aws ssm describe-parameters --parameter-filters Key=Name,Option=BeginsWith,Values=/hannctl/autocontain --query 'length(Parameters)' --output text) ))"
echo
if [ "$left" = 0 ]; then
  echo "모든 리소스가 삭제되었습니다. 더 이상 요금이 나가지 않습니다."
else
  echo "아직 남은 리소스가 있습니다. 몇 분 뒤 bash cleanup.sh 를 한 번 더 실행하세요."
fi
