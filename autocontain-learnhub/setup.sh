#!/usr/bin/env bash
# LearnHub(AutoContain) 실습 초기 구성 스크립트
# 사용법: AWS CloudShell 에서  bash setup.sh
# 하는 일: 스택 확인 → 수강생 샘플 데이터 업로드 → 웹 서버 · 분석 서버 준비 대기
#          → 서비스 동작 확인 → 실습 명령(~/autocontain.env) 저장
# 여러 번 실행해도 같은 결과가 된다.
set -euo pipefail
export AWS_REGION=ap-northeast-2 AWS_DEFAULT_REGION=ap-northeast-2 AWS_PAGER=""
STACK=hannctl-autocontain

step() { echo; echo "━━━ [$1] $2"; }
out()  { aws cloudformation describe-stacks --stack-name "$STACK" \
           --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }

# ----------------------------------------------------------------------------
step 1/5 "CloudFormation 스택 정보 읽기"
status=$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo "없음")
case "$status" in
  CREATE_COMPLETE|UPDATE_COMPLETE) ;;
  *) echo "  스택 상태가 '$status' 입니다. CloudFormation 콘솔에서 CREATE_COMPLETE 가 된 뒤 다시 실행하세요."; exit 1 ;;
esac
ALB=$(out AlbUrl); DATA=$(out DataBucket); EVIDENCE=$(out EvidenceBucket); ASG=$(out WebAsgName)
FORENSIC=$(out ForensicInstanceId); FORENSIC_AZ=$(out ForensicAz); SFN=$(out StateMachineArn)
echo "  서비스 주소     : $ALB"
echo "  수강생 데이터   : s3://$DATA"
echo "  증거 보관소     : s3://$EVIDENCE"
echo "  분석 서버       : $FORENSIC ($FORENSIC_AZ)"

# ----------------------------------------------------------------------------
step 2/5 "수강생 샘플 데이터 업로드 (가상 인물 30명)"
python3 - <<'PY' > /tmp/students.csv
import random
random.seed(7)
last = "김이박최정강조윤장임"
first = ["민준", "서연", "도윤", "하은", "시우", "지유", "주원", "서아", "하준", "지아", "예준", "수아", "지호", "다은", "건우"]
courses = ["AWS 클라우드 입문", "리눅스 서버 운영 기초", "보안 관제(SOC) 실무", "쿠버네티스 시작하기"]
print("id,name,email,phone,course")
for i in range(1, 31):
    print("%d,%s%s,student%02d@example.com,010-0000-%04d,%s" % (i, random.choice(last), random.choice(first), i, i, random.choice(courses)))
PY
aws s3 cp /tmp/students.csv "s3://$DATA/students.csv" --only-show-errors
echo "  s3://$DATA/students.csv ($(($(wc -l < /tmp/students.csv) - 1))명, 실제 인물이 아닌 가상 데이터)"

# ----------------------------------------------------------------------------
step 3/5 "웹 서버 2대가 ALB 상태 검사를 통과할 때까지 대기"
TG=$(aws elbv2 describe-target-groups --names hannctl-ac-web-tg --query 'TargetGroups[0].TargetGroupArn' --output text)
for i in $(seq 1 60); do
  healthy=$(aws elbv2 describe-target-health --target-group-arn "$TG" \
              --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text)
  [ "$healthy" -ge 2 ] && break
  sleep 5
done
aws elbv2 describe-target-health --target-group-arn "$TG" \
  --query 'TargetHealthDescriptions[].[Target.Id,Target.Port,TargetHealth.State]' --output table

# ----------------------------------------------------------------------------
step 4/5 "SSM 연결 확인 (웹 서버 2대 + 분석 서버)"
WEB=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG" \
        --query 'AutoScalingGroups[0].Instances[].InstanceId' --output text)
for i in $(seq 1 60); do
  online=$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$(echo $WEB $FORENSIC | tr ' ' ',')" \
             --query "length(InstanceInformationList[?PingStatus=='Online'])" --output text)
  [ "$online" -ge 3 ] && break
  sleep 5
done
aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$(echo $WEB $FORENSIC | tr ' ' ',')" \
  --query 'InstanceInformationList[].[InstanceId,PingStatus,IPAddress]' --output table

# ----------------------------------------------------------------------------
step 5/5 "동작 확인"
printf '  메인 화면 %s/ → HTTP %s\n' "$ALB" "$(curl -s -o /dev/null -w '%{http_code}' "$ALB/")"
# 실습 중에 쓰는 값과 명령을 저장한다
cat > ~/autocontain.env <<ENV
export AWS_REGION=ap-northeast-2 AWS_DEFAULT_REGION=ap-northeast-2 AWS_PAGER=""
export ALB=$ALB DATA=$DATA EVIDENCE=$EVIDENCE ASG=$ASG FORENSIC=$FORENSIC FORENSIC_AZ=$FORENSIC_AZ SFN=$SFN
ENV
cat >> ~/autocontain.env <<'ENV'
C2=guarddutyc2activityb.com

# web_ids: Auto Scaling 그룹에서 서비스 중인 웹 서버 ID
web_ids() { aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names $ASG \
  --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId" --output text; }

# run 인스턴스ID '명령' : SSM Run Command 로 서버 안에서 명령을 실행하고 결과를 보여 준다 (SSH 없음)
run() { local id=$1; shift; local c s=""
  c=$(aws ssm send-command --instance-ids $id --document-name AWS-RunShellScript --timeout-seconds 60 \
        --parameters "$(jq -cn --arg c "$*" '{commands:[$c]}')" --query Command.CommandId --output text) || return
  for i in $(seq 1 40); do sleep 3
    s=$(aws ssm get-command-invocation --command-id $c --instance-id $id --query Status --output text 2>/dev/null || true)
    case "$s" in Pending|InProgress|Delayed|"") ;; *) break ;; esac; done
  echo "[$id · $s]"
  aws ssm get-command-invocation --command-id $c --instance-id $id --query StandardOutputContent --output text; }

# infect 인스턴스ID : 감염 시뮬레이터 실행 (실제 침투 없이 감염 이후의 행위만 재현, 서버 안에서 약 3분 동안 계속된다)
infect() { local c s=""
  c=$(aws ssm send-command --instance-ids $1 --document-name hannctl-ac-simulate-infection \
        --query Command.CommandId --output text) || return
  echo "감염 시뮬레이터 실행: $1"
  for i in $(seq 1 60); do sleep 3
    s=$(aws ssm get-command-invocation --command-id $c --instance-id $1 --query Status --output text 2>/dev/null || true)
    case "$s" in Pending|InProgress|Delayed|"") ;; *) break ;; esac; done
  aws ssm get-command-invocation --command-id $c --instance-id $1 --query StandardOutputContent --output text; }

# watch_start / watch_report : 1초마다 서비스에 접속해 응답 코드와 응답한 서버를 ~/svc.log 에 기록 (최대 20분)
watch_start() { rm -f ~/svc.log
  nohup bash -c 'for i in $(seq 1 1200); do r=$(curl -s -m 2 -w " %{http_code}" '"$ALB"'/); \
    echo "$(date +%H:%M:%S) ${r##* } $(grep -o "i-[0-9a-f]*" <<<"$r" | head -1)"; sleep 1; done' >> ~/svc.log 2>/dev/null &
  disown; echo "서비스 응답 기록 시작 (1초마다 → ~/svc.log)"; }
watch_report() { echo "기록 $(wc -l < ~/svc.log)건 ($(head -1 ~/svc.log | cut -d' ' -f1) ~ $(tail -1 ~/svc.log | cut -d' ' -f1))"
  echo "응답 코드별:"; awk '{print "  "$2}' ~/svc.log | sort | uniq -c
  echo "응답한 서버별:"; awk '$2==200{print "  "$3}' ~/svc.log | sort | uniq -c; }

# dnslog [분] : 최근 N분(기본 15분) 동안 C&C 도메인을 질의한 기록 (시각 · 인스턴스 · 결과 · DNS Firewall)
dnslog() { aws logs filter-log-events --log-group-name /hannctl/autocontain/dns \
  --start-time $(( ($(date +%s) - ${1:-15} * 60) * 1000 )) --filter-pattern "{ \$.query_name = \"$C2.\" }" --output json |
  jq -r '.events[].message | fromjson | [(.query_timestamp[11:19]), .srcids.instance, .query_name, .rcode, (.firewall_rule_action // "-")] | @tsv' |
  sort | uniq -c | tail -n 12; }

# executions : 대응 워크플로 실행 기록 (시작 시각 · 상태 · 탐지 경로 · 결과)
executions() { local e
  for e in $(aws stepfunctions list-executions --state-machine-arn $SFN --query 'sort_by(executions,&startDate)[].executionArn' --output text); do
    aws stepfunctions describe-execution --execution-arn $e --output json | jq -r '[(.startDate[11:19]), .status,
      (.input | fromjson | if .source == "aws.guardduty" then "GuardDuty     " else "자체 규칙(경보)" end),
      (if .status == "SUCCEEDED" then (.output | fromjson | if .skip then "건너뜀: 이미 처리했거나 대상 아님" else "격리 후 종료까지 완료" end)
       elif .status == "RUNNING" then "진행 중 (종료 승인 대기)" else "-" end)] | join("   ")'; done; }

# incident : 가장 최근 사고 기록 (증거 보관소의 record.json)
incident() { local k
  k=$(aws s3api list-objects-v2 --bucket $EVIDENCE --prefix incidents/ \
        --query "reverse(sort_by(Contents[?ends_with(Key,'record.json')],&LastModified))[0].Key" --output text)
  aws s3 cp s3://$EVIDENCE/$k - | jq '{"사고번호":.incidentId, "인스턴스":.instanceId, "가용영역":.availabilityZone, "탐지방법":.detectedBy,
    "최초C&C질의":.timeline.firstSeenAt, "탐지_대응시작":.timeline.detectedAt, "격리완료":.timeline.isolatedAt,
    "탐지까지_초":.secondsToDetect, "격리까지_초":.secondsToIsolate, "권한회수정책":.revokedPolicy,
    "스냅샷":.snapshots, "증거파일":[.files[] | {key, sha256}]}'; }

# approve : 격리된 인스턴스 종료를 승인한다 (대응 워크플로의 마지막 단계)
approve() { local v
  v=$(aws ssm get-parameter --name /hannctl/autocontain/approval --query Parameter.Value --output text) || return
  echo "$v" | jq -r '"승인 대상: \(.incidentId) \(.instanceId)"'
  aws stepfunctions send-task-success --task-token "$(echo "$v" | jq -r .token)" --task-output '{"approved":true}' && echo "종료 승인 완료"; }
ENV
echo
echo "완료. 실습 명령을 불러온 뒤 GUIDE.md 의 다음 단계로 진행하세요:"
echo "  source ~/autocontain.env && echo \$ALB"
