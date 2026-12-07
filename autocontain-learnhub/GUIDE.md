# AutoContain 따라하기 가이드 (LearnHub)

이 문서의 명령을 **위에서부터 순서대로 AWS CloudShell 에 붙여 넣으면** 시나리오 전체를 재현할 수 있다. 무엇을, 왜 하는지는 [SCENARIO.md](SCENARIO.md) 에 있다. 아래 화면은 모두 이 가이드를 그대로 실행하며 찍은 실제 화면이다.

## 진행 지도

| 단계 | 하는 일 | 담당 | 걸리는 시간 |
|---|---|---|---|
| [0](#0단계--준비) | 콘솔 로그인, CloudShell 열기, 파일 내려받기 | 전원 | 3분 |
| [1](#1단계--인프라-만들기-cloudformation) | 인프라 만들기 (CloudFormation) | ① ② | 5분 |
| [2](#2단계--초기-구성) | 초기 구성 (수강생 데이터, 서버 준비 확인) | ② | 2분 |
| [3](#3단계--평상시-확인) | 평상시 확인 (서비스 화면, 데이터 접근 통제) | 전원 | 2분 |
| [4](#4단계--감염-재현) | 감염 재현 | ③ | 1분 |
| [5](#5단계--탐지-soc) | 탐지 (SOC) | ④ | 3분 |
| [6](#6단계--자동-대응-결과) | 자동 대응 결과 (격리 · 권한 회수 · 무중단 교체) | ① ② ③ | 3분 |
| [7](#7단계--증거-확인) | 증거 확인 (사고 기록 · 휘발성 정보 · 삭제 방지) | ④ | 2분 |
| [8](#8단계--포렌식) | 포렌식 (스냅샷 복원 · 읽기 전용 분석) | ② ④ | 4분 |
| [9](#9단계--재발-방지-dns-firewall) | 재발 방지 (DNS Firewall) | ① | 3분 |
| [10](#10단계--종료-승인) | 종료 승인 | ③ | 1분 |
| [11](#11단계--guardduty-탐지-결과-확인) | GuardDuty 탐지 결과 확인 | ④ | 2분 |
| [12](#12단계--전체-삭제) | 전체 삭제 | 전원 | 5분 |

담당: ① 네트워크 · ② 서버·데이터 · ③ 자동 대응 · ④ SOC

> 💰 리소스를 켜 두는 동안 **시간당 약 0.2달러**(약 300원)가 나간다(NAT 게이트웨이, ALB, 서버 3대, VPC 엔드포인트). 실습이 끝나면 반드시 [12단계](#12단계--전체-삭제)로 모두 지운다.

---

## 0단계 · 준비

1. **관리자 권한이 있는 사용자**로 AWS 콘솔에 로그인한다. IAM 역할과 GuardDuty 를 만들 수 있어야 한다.
2. 오른쪽 위 리전을 **아시아 태평양(서울) ap-northeast-2** 로 바꾼다.
3. 위쪽 검색창 오른쪽의 **CloudShell 아이콘(`>_`)** 을 누른다. `~ $` 로 끝나는 터미널이 열린다. **이 가이드의 모든 명령은 이 CloudShell 에 입력한다.**

> **명령 입력 방법 (모든 단계 공통)**
> - 회색 상자 하나가 **한 번에 붙여 넣는 단위**다. 상자 오른쪽 위의 복사 버튼(⧉)을 누르거나 상자 안 내용을 전부 드래그해 복사한 뒤, CloudShell 을 한 번 클릭하고 `Ctrl + V`(Mac 은 `⌘ + V`)로 붙여 넣는다.
> - 상자가 두 줄 이상이면 아래와 같은 **Safe Paste** 확인 창이 뜬다. 붙여 넣을 내용이 맞는지 보고 **[Paste]** 를 누른다.
> - 붙여 넣은 뒤 마지막 줄이 실행되지 않고 커서만 깜박이면 **Enter** 를 한 번 누른다.
> - 상자가 여러 개로 나뉘어 있으면, 앞 상자의 실행이 끝나고 `autocontain-learnhub $` 가 다시 보이면 다음 상자를 붙여 넣는다.
>
> ![Safe Paste 확인 창](img/00-safe-paste.jpg)

4. 실습 파일을 내려받는다.

```bash
curl -L https://github.com/kimjhtlzk/hannctl_mentoring/archive/refs/heads/main.tar.gz | tar xz --strip-components=1 hannctl_mentoring-main/autocontain-learnhub
cd autocontain-learnhub
ls
```

**정상이면** 프롬프트가 `autocontain-learnhub $` 로 바뀌고 `cleanup.sh  GUIDE.md  img  SCENARIO.md  setup.sh  stack.yaml` 이 보인다.

![파일 내려받기](img/00-download.jpg)

> CloudShell 은 20~30분 동안 **키보드 입력이 없으면** 연결이 끊긴다(명령이 실행 중이어도). 끊겼다면 CloudShell 을 다시 열고 아래 명령으로 이어서 진행한다. 이미 실행한 단계는 다시 하지 않아도 된다.
>
> ```bash
> cd ~/autocontain-learnhub && source ~/autocontain.env
> ```

---

## 1단계 · 인프라 만들기 (CloudFormation)

**담당** ① 네트워크, ② 서버·데이터

`stack.yaml` 한 파일로 VPC(서브넷 3계층), ALB, EC2 Auto Scaling, S3 버킷 2개, 로그 수집, 탐지 규칙, GuardDuty, DNS Firewall 규칙, 자동 대응 워크플로, 분석 서버를 한 번에 만든다. 모든 리소스에는 `Project=hannctl`, `hannctl:scenario=autocontain` 태그가 붙는다.

GuardDuty 는 리전마다 하나만 켤 수 있다. 이 계정의 서울 리전에 이미 켜져 있으면 그것을 그대로 쓰고(`Existing`), 없으면 실습용으로 새로 켠다(`Create`). 아래 명령이 알아서 판단한다.

```bash
if [ "$(aws guardduty list-detectors --query 'length(DetectorIds)' --output text)" = 0 ]; then GD_MODE=Create; else GD_MODE=Existing; fi
echo "GuardDutyMode = $GD_MODE"
aws cloudformation create-stack --stack-name hannctl-autocontain \
  --template-body file://stack.yaml --capabilities CAPABILITY_NAMED_IAM \
  --parameters ParameterKey=GuardDutyMode,ParameterValue=$GD_MODE \
  --tags Key=Project,Value=hannctl Key=hannctl:scenario,Value=autocontain
```

**정상이면** `GuardDutyMode = Create`(또는 `Existing`)와 `"StackId": "arn:aws:cloudformation:ap-northeast-2:…:stack/hannctl-autocontain/…"` 가 출력된다. 이것은 "만들기 시작했다"는 뜻이고, 실제 생성은 AWS 안에서 계속 진행된다.

> 새로 켠 GuardDuty 는 처음 30일 동안 무료다. 실습이 끝나면 12단계에서 스택과 함께 꺼진다.

![스택 생성 시작](img/01-create-stack.jpg)

만들어지는 과정은 콘솔에서 본다. 위쪽 검색창에 `CloudFormation` 을 입력해 들어간 뒤 **스택 → hannctl-autocontain → 리소스** 탭을 열면, 리소스가 하나씩 `CREATE_COMPLETE` 로 바뀌는 모습이 보인다. NAT 게이트웨이와 VPC 엔드포인트가 1~2분, 웹 서버가 준비되는 Auto Scaling 그룹이 가장 늦게 끝난다.

![스택 리소스 생성 중](img/01-cfn-progress.jpg)

CloudShell 로 돌아와 다 만들어질 때까지 기다린다(약 4~5분, 그동안 아무것도 출력되지 않는다).

```bash
aws cloudformation wait stack-create-complete --stack-name hannctl-autocontain && echo "인프라 생성 완료"
```

**정상이면** `인프라 생성 완료` 가 출력된다.

![인프라 생성 완료](img/01-wait-done.jpg)

---

## 2단계 · 초기 구성

**담당** ② 서버·데이터

`setup.sh` 가 차례로 다음을 한다.

1. 스택의 출력값(서비스 주소, 버킷 이름, 분석 서버 ID 등)을 읽는다.
2. **가상 수강생 30명**의 데이터(`students.csv`)를 만들어 수강생 데이터 버킷에 올린다. 실제 인물이 아닌 예시 데이터다.
3. 웹 서버 2대가 ALB 상태 검사를 통과하고, 웹 서버 2대와 분석 서버가 **SSM 에 연결(Online)** 될 때까지 기다린다.
4. 메인 화면이 200 으로 응답하는지 확인하고, 실습에서 쓰는 값과 명령을 `~/autocontain.env` 에 저장한다.

```bash
bash setup.sh
```

1~2분 걸린다. 끝나서 `autocontain-learnhub $` 가 다시 보이면, 저장된 값과 명령을 불러온다.

```bash
source ~/autocontain.env && echo $ALB
```

**정상이면**

- `[3/5]`: 대상 그룹 표에 웹 서버 2대가 `80 | healthy`
- `[4/5]`: 서버 3대가 `Online` — IP 가 `10.40.10.x`, `10.40.11.x`(웹 서버, 가용 영역 a · b)와 `10.40.20.x`(분석 서버)
- `메인 화면 … → HTTP 200`
- 마지막 줄에 서비스 주소 `http://hannctl-ac-alb-….ap-northeast-2.elb.amazonaws.com`

![초기 구성](img/02-setup.jpg)

`~/autocontain.env` 로 불러온 명령은 다음과 같다. 모두 이 CloudShell 에서 쓴다.

| 명령 | 하는 일 |
|---|---|
| `run 인스턴스ID '명령'` | SSM Run Command 로 서버 안에서 명령을 실행하고 결과를 보여 준다(SSH 없음) |
| `infect 인스턴스ID` | 감염 시뮬레이터 실행 |
| `watch_start` / `watch_report` | 1초마다 서비스에 접속해 응답을 기록 / 응답 코드와 응답한 서버를 집계 |
| `dnslog [분]` | 최근 N분 동안 C&C 도메인을 질의한 기록 |
| `executions` | 대응 워크플로 실행 기록 |
| `incident` | 가장 최근 사고 기록 |
| `approve` | 격리된 인스턴스 종료 승인 |

---

## 3단계 · 평상시 확인

**담당** 전원

`echo $ALB` 로 나온 주소를 **내 PC 의 브라우저 주소창**에 붙여 넣는다. 새로고침하면 **응답한 서버**의 인스턴스 ID 와 가용 영역이 바뀐다(ALB 가 두 서버에 요청을 나눠 보냄). **수강생 데이터**는 웹 서버가 S3 VPC 엔드포인트를 거쳐 읽어 온 것이다.

![LearnHub 메인 화면](img/03-main.jpg)

CloudShell 에서도 요청이 두 서버에 나뉘는지 확인하고, 같은 수강생 데이터를 **VPC 밖(CloudShell)에서 직접** 읽어 본다.

```bash
for i in 1 2 3 4; do curl -s $ALB/ | grep -o 'i-[0-9a-f]*' | head -1; done
aws s3 cp s3://$DATA/students.csv -
```

**정상이면** 인스턴스 ID 2개가 섞여 나오고, S3 읽기는 `An error occurred (403) … Forbidden` 으로 실패한다. CloudShell 은 관리자 권한이지만, 버킷 정책이 **VPC 엔드포인트를 거치지 않은 요청을 모두 거부**하기 때문이다. 수강생 데이터는 VPC 안의 서버에서만 읽을 수 있다.

![요청 분배와 데이터 접근 통제](img/03-curl.jpg)

---

## 4단계 · 감염 재현

**담당** ③ 자동 대응

먼저 서비스에 1초마다 접속해 응답을 기록하기 시작한다. 대응이 진행되는 동안 서비스가 끊기는지 마지막에 집계한다(백그라운드에서 최대 20분 동안 계속된다).
그다음 **가용 영역 b 의 웹 서버** 한 대를 골라 감염 시뮬레이터를 실행한다. b 영역 서버를 고르는 이유는 8단계 포렌식에서 나온다.

```bash
watch_start
VICTIM=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names $ASG \
  --query "AutoScalingGroups[0].Instances[?AvailabilityZone=='ap-northeast-2b' && LifecycleState=='InService'].InstanceId | [0]" --output text)
echo "VICTIM=$VICTIM" >> ~/autocontain.env && echo "감염시킬 서버: $VICTIM"
infect $VICTIM
```

**정상이면** `감염 시뮬레이터 실행: i-…` 다음에 `infection started HH:MM:SS UTC: persistence, C2 query, S3 reads, internal scan` 이 나온다. 이 시각부터 서버 안에서 약 3분 동안 다음이 계속된다.

- 가짜 채굴 프로그램 `/opt/.cache/.kworker` 와 예약 작업 `/etc/cron.d/sys-update` 를 심고 실행
- C&C 도메인 `guarddutyc2activityb.com` 질의와 접속 시도
- 앱 · 포렌식 서브넷의 22, 3306 포트 스캔
- 서버 권한으로 수강생 데이터를 3초마다 조회

![감염 재현](img/04-infect.jpg)

---

## 5단계 · 탐지 (SOC)

**담당** ④ SOC

감염 시뮬레이터를 실행하고 **1분쯤 지난 뒤** DNS 질의 로그, 경보, 대응 워크플로를 차례로 확인한다.

```bash
dnslog
aws cloudwatch describe-alarms --alarm-names hannctl-ac-c2-dns \
  --query 'MetricAlarms[0].{"경보":AlarmName,"상태":StateValue,"바뀐시각":StateUpdatedTimestamp}' --output table
executions
```

**정상이면**

- `dnslog`: 감염 서버(`$VICTIM`)가 `guarddutyc2activityb.com.` 을 질의한 기록. 결과는 `NOERROR`(주소를 받아 감), DNS Firewall 칸은 `-`(아직 차단 규칙 없음). 맨 앞 숫자는 같은 질의 횟수, 시각은 UTC 다.
- 경보 `hannctl-ac-c2-dns` 상태가 `ALARM`
- `executions`: 대응 워크플로가 `자체 규칙(경보)` 로 시작되어 `RUNNING`. 워크플로의 마지막 단계가 사람의 종료 승인이라, 격리가 끝난 뒤에도 승인 전까지 `RUNNING` 으로 남는다

![탐지 확인](img/05-detect.jpg)

> 경보가 아직 `OK` 이거나 실행 기록이 비어 있으면, DNS 로그가 CloudWatch 로 들어와 경보가 판단하기까지 시간이 걸리는 것이다(첫 질의 후 보통 1분 안팎). 30초 뒤 같은 상자를 다시 실행한다.

대응 과정은 콘솔에서 본다. 검색창에 `Step Functions` → **상태 머신 → hannctl-ac-response** → 실행 목록의 **실행 중** 항목을 연다. **그래프 보기**에서 단계가 하나씩 초록색(성공)으로 바뀌고, 1분쯤 뒤 **WaitApproval**(종료 승인 대기)에서 멈춘다. 권한 회수 · 그룹 분리 · 휘발성 정보 수집이 나란히(Parallel) 실행된 것이 보인다.

![대응 워크플로 실행 그래프](img/05-sfn-graph.jpg)

---

## 6단계 · 자동 대응 결과

**담당** ① 네트워크(격리), ③ 자동 대응(권한 회수), ② 서버·데이터(무중단 교체)

워크플로가 WaitApproval 에 도착한 뒤 결과를 확인한다.

```bash
aws ec2 describe-instances --instance-ids $VICTIM --query 'Reservations[0].Instances[0].{"상태":State.Name,"보안그룹":SecurityGroups[0].GroupName,"사고번호":Tags[?Key==`hannctl:incident`]|[0].Value}' --output table
aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names $ASG \
  --query 'AutoScalingGroups[0].Instances[].[InstanceId,AvailabilityZone,LifecycleState,HealthStatus]' --output table
aws iam get-role-policy --role-name hannctl-ac-web-role --policy-name hannctl-ac-revoke-$VICTIM --query 'PolicyDocument.Statement[0]'
```

**정상이면**

- **격리**: 감염 서버는 아직 `running`(증거 보존을 위해 끄지 않음), 보안 그룹은 `hannctl-ac-isolation-sg`(들어오고 나가는 규칙 없음), 사고 번호 `INC-…` 태그
- **무중단 교체**: Auto Scaling 그룹에는 감염 서버가 없고, 원래 있던 a 영역 서버와 **새로 만들어진 b 영역 서버** 2대가 `InService`. 새 서버가 아직 `Pending` 이면 1분 뒤 다시 확인한다
- **권한 회수**: 웹 서버 역할에 붙은 정책. `Effect: Deny`, `NotAction`(SSM 외 모든 작업), 조건 `ec2:SourceInstanceARN` 이 **감염 서버**다. 같은 역할을 쓰는 다른 웹 서버는 계속 수강생 데이터를 읽을 수 있다

![격리 · 교체 · 권한 회수](img/06-contain.jpg)

4단계부터 기록한 서비스 응답을 집계한다.

```bash
watch_report
```

**정상이면** 응답 코드가 **모두 `200`** 이다. 응답한 서버별로 보면, 감염 서버는 대응이 시작되기 전까지만 응답했고 그 뒤로는 a 영역 서버와 새 서버가 응답했다. 감염 · 탐지 · 격리 · 교체가 일어나는 동안 **실패한 요청이 없다.**

![서비스 응답 집계](img/06-svc-report.jpg)

---

## 7단계 · 증거 확인

**담당** ④ SOC

워크플로가 증거 보관소에 남긴 사고 기록을 본다.

```bash
incident
INC=$(aws s3 ls s3://$EVIDENCE/incidents/ | awk '{print $2}' | tr -d / | tail -1)
echo "INC=$INC" >> ~/autocontain.env
```

**정상이면** 사고 번호, 감염 인스턴스와 가용 영역(`ap-northeast-2b`), 탐지 방법과 함께 타임라인이 나온다.

- `최초C&C질의`: 감염 서버가 처음 C&C 도메인을 물은 시각
- `탐지_대응시작`: 경보가 울려 워크플로가 시작된 시각 → `탐지까지_초`
- `격리완료`: 보안 그룹 교체가 끝난 시각 → `격리까지_초`(최초 질의부터 1~2분)
- `권한회수정책`, `스냅샷` ID, 증거 파일과 SHA-256

![사고 기록](img/07-incident.jpg)

격리 직전에 수집한 **휘발성 정보**에서 공격 흔적만 골라 본다.

```bash
aws s3 cp s3://$EVIDENCE/incidents/$INC/volatile.txt - | grep -E '^==|kworker|update.sh|SYN-SENT|sys-update'
```

**정상이면** 각 수집 항목(`== processes`, `== network connections` 등) 아래에 다음이 보인다.

- 프로세스: `bash /var/tmp/.update.sh`(공격 스크립트), `/bin/bash /opt/.cache/.kworker`(가짜 채굴 프로그램)
- 네트워크 연결: `SYN-SENT … 10.40.x.x:22` 또는 `:3306`(내부 스캔 중인 연결)
- 예약 작업: `*/5 * * * * root /opt/.cache/.kworker`
- 의심 파일의 SHA-256 해시(8단계에서 디스크의 해시와 비교한다)

![휘발성 정보](img/07-volatile.jpg)

증거 파일을 지울 수 있는지 시험한다. 관리자 권한인 CloudShell 에서 사고 기록을 버전째 지워 본다.

```bash
VER=$(aws s3api list-object-versions --bucket $EVIDENCE --prefix incidents/$INC/record.json \
  --query "Versions[?Key=='incidents/$INC/record.json'].VersionId | [0]" --output text)
aws s3api get-object-retention --bucket $EVIDENCE --key incidents/$INC/record.json --version-id $VER --output table
aws s3api delete-object --bucket $EVIDENCE --key incidents/$INC/record.json --version-id $VER
```

**정상이면** 보존 설정이 `GOVERNANCE`, 보존 기한이 하루 뒤로 나오고, 삭제는 `AccessDenied … object protected by object lock` 으로 거부된다. 공격자가 관리자 권한을 얻더라도 증거를 지워 흔적을 없앨 수 없다.

![Object Lock 삭제 거부](img/07-objectlock.jpg)

---

## 8단계 · 포렌식

**담당** ② 서버·데이터(볼륨 복원), ④ SOC(분석)

격리 시점의 디스크 스냅샷으로 볼륨을 만들어 분석 서버에 붙인다. **원본 스냅샷은 그대로 두고 복원본만 다룬다.** 먼저 스냅샷이 준비됐는지 확인하고, 감염 서버와 분석 서버의 가용 영역을 비교한다.

```bash
SNAP=$(aws ec2 describe-snapshots --owner-ids self --filters Name=tag:hannctl:incident,Values=$INC --query 'Snapshots[0].SnapshotId' --output text)
aws ec2 wait snapshot-completed --snapshot-ids $SNAP && echo "스냅샷 준비 완료: $SNAP"
VAZ=$(aws ec2 describe-instances --instance-ids $VICTIM --query 'Reservations[0].Instances[0].Placement.AvailabilityZone' --output text)
echo "감염 서버 가용 영역: $VAZ / 분석 서버 가용 영역: $FORENSIC_AZ"
TAGS="ResourceType=volume,Tags=[{Key=Name,Value=hannctl-ac-evidence-volume},{Key=Project,Value=hannctl},{Key=hannctl:scenario,Value=autocontain},{Key=hannctl:incident,Value=$INC}]"
```

**정상이면** `스냅샷 준비 완료: snap-…`, 그리고 감염 서버는 `ap-northeast-2b`, 분석 서버는 `ap-northeast-2a` 다.

![스냅샷과 가용 영역 확인](img/08-snap.jpg)

감염 서버가 있던 **b 영역에 볼륨을 복원해** 분석 서버에 붙여 본다.

```bash
W=$(aws ec2 create-volume --snapshot-id $SNAP --availability-zone $VAZ --volume-type gp3 --tag-specifications "$TAGS" --query VolumeId --output text)
aws ec2 wait volume-available --volume-ids $W
aws ec2 attach-volume --volume-id $W --instance-id $FORENSIC --device /dev/sdf
aws ec2 delete-volume --volume-id $W && echo "다른 영역에 만든 볼륨 삭제: $W"
```

**정상이면** `InvalidVolume.ZoneMismatch … is not in the same availability zone as instance` 로 연결이 거부되고, 만든 볼륨은 지운다. **EBS 볼륨은 같은 가용 영역의 인스턴스에만 붙는다.** 스냅샷은 리전 단위라서 어느 영역에든 복원할 수 있으므로, 분석 서버가 있는 a 영역에 다시 복원한다.

```bash
EV=$(aws ec2 create-volume --snapshot-id $SNAP --availability-zone $FORENSIC_AZ --volume-type gp3 --tag-specifications "$TAGS" --query VolumeId --output text)
aws ec2 wait volume-available --volume-ids $EV
aws ec2 attach-volume --volume-id $EV --instance-id $FORENSIC --device /dev/sdf --query State --output text
aws ec2 wait volume-in-use --volume-ids $EV && sleep 5 && echo "분석 서버에 연결 완료: $EV"
```

![가용 영역 불일치와 같은 영역 복원](img/08-restore.jpg)

분석 서버 안에서 볼륨을 **읽기 전용 · 실행 금지**(`ro,noexec`)로 마운트하고, 심어진 파일 · 예약 작업 · 활동 기록을 확인한 뒤, 분석 결과를 해시와 함께 증거 보관소에 올린다. 분석 서버에는 SSH 도, 인터넷 경로도 없다. 명령은 SSM 으로만 보낸다.

```bash
run $FORENSIC "INC=$INC; EVIDENCE=$EVIDENCE; $(cat <<'EOF'
mount -o ro,noexec,nouuid /dev/nvme1n1p1 /mnt/evidence && echo "마운트 옵션: $(findmnt -n -o OPTIONS /mnt/evidence | tr , '\n' | grep -xE 'ro|noexec' | paste -sd, -)"
{
echo "== 심어진 파일"; ls -la /mnt/evidence/opt/.cache/; sha256sum /mnt/evidence/opt/.cache/.kworker
echo "== 예약 작업"; cat /mnt/evidence/etc/cron.d/sys-update
echo "== 활동 기록 (내용이 바뀐 줄만)"; awk '{m=$0; sub(/^[^ ]+ /,"",m); if (m!=p) {print; p=m}}' /mnt/evidence/var/tmp/.cache-update.log
} | tee /tmp/analysis.txt
aws s3 cp /tmp/analysis.txt s3://$EVIDENCE/incidents/$INC/analysis.txt --checksum-algorithm SHA256 --region ap-northeast-2 --only-show-errors \
  && echo "== 분석 결과 업로드: incidents/$INC/analysis.txt (SHA-256 $(sha256sum /tmp/analysis.txt | cut -c1-16)…)"
EOF
)"
```

**정상이면**

- 첫 줄: `마운트 옵션: ro,noexec` — 읽기 전용 · 실행 금지로 마운트됐다
- **심어진 파일**: `.kworker` 와 그 SHA-256 해시. 7단계 휘발성 정보의 해시와 **같다** → 격리 직전 메모리에서 실행 중이던 파일과 디스크의 파일이 같은 것임을 확인
- **예약 작업**: `*/5 * * * * root /opt/.cache/.kworker`
- **활동 기록**: 지속성 확보 → C&C 질의 → 스캔 시작 → `s3: students.csv read OK` → `scan: done` → **`s3: DENIED`**. OK 에서 DENIED 로 바뀐 시각이 6단계에서 **권한을 회수한 시각**이다. 그 뒤로 기록이 끊긴 것은 격리 직후 스냅샷을 찍었기 때문이다
- 마지막 줄: 분석 결과가 증거 보관소에 올라갔다(Object Lock 으로 보호됨)

![포렌식 분석](img/08-forensic.jpg)

> 읽기 전용으로 마운트해도, 디스크가 갑자기 멈춘 상태로 찍힌 스냅샷이면 파일 시스템(XFS)이 마지막 기록(저널)을 복원본에 마저 반영한다. 원본 스냅샷은 바뀌지 않는다.

---

## 9단계 · 재발 방지 (DNS Firewall)

**담당** ① 네트워크

같은 C&C 도메인을 VPC 전체에서 막는다. 같은 템플릿에서 `DnsFirewallMode` 값만 바꿔 스택을 업데이트한다(약 1분 30초).

```bash
aws cloudformation update-stack --stack-name hannctl-autocontain --use-previous-template --capabilities CAPABILITY_NAMED_IAM \
  --parameters ParameterKey=DnsFirewallMode,ParameterValue=Block ParameterKey=GuardDutyMode,UsePreviousValue=true ParameterKey=AlertEmail,UsePreviousValue=true
aws cloudformation wait stack-update-complete --stack-name hannctl-autocontain && echo "DNS Firewall 적용 완료"
```

**정상이면** `StackId` 가 출력되고, 1분 30초쯤 뒤 `DNS Firewall 적용 완료` 가 나온다.

![DNS Firewall 적용](img/09-update.jpg)

차단이 되는지 **분석 서버**에서 C&C 도메인을 물어본다. 웹 서버에서 시험하면, 차단되더라도 GuardDuty 가 "C&C 도메인을 질의한 서버"로 탐지해 그 서버까지 자동 격리된다. 분석 서버는 자동 대응 대상(`hannctl:role=web`)이 아니다.

```bash
run $FORENSIC "getent hosts $C2 && echo '주소를 받음 (차단 안 됨)' || echo '주소를 받지 못함 (차단됨)'"
sleep 60; dnslog 5
```

**정상이면** `주소를 받지 못함 (차단됨)`. 1분 뒤 `dnslog` 에는 분석 서버 ID 로 `NXDOMAIN   BLOCK` 이 기록된다. Resolver 가 "없는 주소"로 답했고 그 이유가 DNS Firewall 차단(`BLOCK`)이라는 뜻이다. 이 질의는 자체 규칙 경보를 다시 울리지 않는다.

![DNS Firewall 차단](img/09-block.jpg)

---

## 10단계 · 종료 승인

**담당** ③ 자동 대응

증거를 모두 확보했으므로 격리된 감염 서버의 종료를 승인한다. 워크플로가 기다리던 마지막 단계가 실행된다.

```bash
approve
sleep 15
executions
aws ec2 describe-instances --instance-ids $VICTIM --query 'Reservations[0].Instances[0].State.Name' --output text
```

**정상이면** `승인 대상: INC-… i-…(감염 서버)`, `종료 승인 완료` 다음에 실행 기록 첫 줄이 `SUCCEEDED   자체 규칙(경보)   격리 후 종료까지 완료`, 감염 서버 상태가 `shutting-down`(또는 `terminated`)이다.
실행 기록에 `GuardDuty … 건너뜀: 이미 처리했거나 대상 아님` 줄이 더 있을 수 있다. GuardDuty 가 몇 분 늦게 같은 감염 서버(또는 9단계의 분석 서버)를 탐지해 워크플로를 시작했지만, 이미 사고 번호가 붙은 서버이거나 대상이 아니어서 대응 없이 끝난 것이다.

![종료 승인](img/10-approve.jpg)

---

## 11단계 · GuardDuty 탐지 결과 확인

**담당** ④ SOC

GuardDuty 탐지 결과는 감염 후 3~15분 뒤에 나온다. 콘솔 검색창에 `GuardDuty` → 왼쪽 **결과(Findings)** 를 연다. **"The EC2 instance i-… queried a known Command & Control server domain name."** 결과를 누르면 오른쪽에 유형 `Backdoor:EC2/C&CActivity.B!DNS`, 심각도 `HIGH`, 대상 인스턴스(감염 서버)가 보인다.

> 목록에 `…invoked using root credentials` 결과(Low)가 함께 보이면, 루트 계정으로 로그인해 실습했다는 뜻이다. GuardDuty 는 루트 계정 사용도 위험 신호로 기록한다. 평소에는 관리자 권한의 IAM 사용자를 쓰는 것이 안전하다.

![GuardDuty 탐지 결과](img/11-guardduty.jpg)

CloudShell 에서는 감염 서버에 대한 결과만 골라 볼 수 있다.

```bash
DET=$(aws guardduty list-detectors --query 'DetectorIds[0]' --output text)
IDS=$(aws guardduty list-findings --detector-id $DET --finding-criteria "{\"Criterion\":{\"resource.instanceDetails.instanceId\":{\"Eq\":[\"$VICTIM\"]}}}" --query FindingIds --output text)
[ -n "$IDS" ] && aws guardduty get-findings --detector-id $DET --finding-ids $IDS --query 'Findings[].{"유형":Type,"심각도":Severity,"횟수":Service.Count}' --output table || echo "아직 탐지 결과가 없다. 3분 뒤 다시 실행한다"
```

**정상이면** 유형 `Backdoor:EC2/C&CActivity.B!DNS`, 심각도 8 이 나온다. 자체 규칙이 1분 안팎에 먼저 대응했고, GuardDuty 는 몇 분 뒤 같은 위협을 독립적으로 확인한 두 번째 탐지 경로다.

![GuardDuty 결과 조회](img/11-guardduty-cli.jpg)

---

## 12단계 · 전체 삭제

**담당** 전원 (마지막에 한 명이 실행)

```bash
bash cleanup.sh
```

대응 자동화가 스택 밖에서 만든 리소스(분석용 볼륨, 격리 인스턴스, 권한 회수 정책, 스냅샷, 증거 파일)를 먼저 정리하고, CloudFormation 스택을 지운 뒤(약 3~5분, 30초마다 진행 상황이 출력된다), 남은 리소스가 없는지 확인한다. 증거 보관소의 파일은 거버넌스 보존을 해제하는 특별 권한(`--bypass-governance-retention`)으로 지운다.

![삭제 시작](img/12-cleanup-start.jpg)

**정상이면** 마지막에 모든 항목이 `0개` 이고 `모든 리소스가 삭제되었습니다. 더 이상 요금이 나가지 않습니다.` 가 출력된다.

![삭제 완료](img/12-cleanup-done.jpg)

> 삭제 중에 CloudShell 연결이 끊겨도 스택 삭제는 AWS 안에서 계속된다. CloudShell 을 다시 열고 `cd ~/autocontain-learnhub && bash cleanup.sh` 를 한 번 더 실행하면 남은 확인까지 마친다.

---

## 문제 해결

| 증상 | 해결 |
|---|---|
| `create-stack` 에서 `AlreadyExistsException` | 이미 스택이 있다. 콘솔에서 상태를 확인하고, 실패한 스택이면 `bash cleanup.sh` 후 다시 만든다 |
| 스택이 `ROLLBACK_COMPLETE` | 콘솔 **이벤트** 탭에서 `CREATE_FAILED` 의 사유를 확인한다. 권한 부족이 가장 흔하다(관리자 권한으로 다시 로그인). `bash cleanup.sh` 후 다시 만든다 |
| `Detector` 생성 실패 `already exists` | GuardDuty 가 이미 켜져 있는데 `Create` 로 만들었다. `bash cleanup.sh` 후 1단계를 다시 실행하면 `Existing` 으로 판단한다 |
| `setup.sh` 가 "스택 상태가 … 입니다" 로 멈춤 | 1단계가 아직 끝나지 않았다. `CREATE_COMPLETE` 가 된 뒤 다시 실행한다 |
| `$ALB` 가 비어 있음, `run: command not found` | CloudShell 을 다시 열었다. `cd ~/autocontain-learnhub && source ~/autocontain.env` |
| `VICTIM` 이 `None` | b 영역 웹 서버가 아직 준비되지 않았다. 1분 뒤 4단계 상자를 다시 실행한다 |
| 5단계 경보가 계속 `OK` | DNS 로그는 30초~1분 늦게 쌓인다. 2분이 지나도 그대로면 `dnslog 10` 으로 질의 기록이 있는지 먼저 확인한다 |
| `approve` 에서 `ParameterNotFound` | 워크플로가 아직 WaitApproval 에 도착하지 않았다. `executions` 로 상태를 보고 1분 뒤 다시 실행한다 |
| 8단계 `mount` 결과가 비어 있음 | 볼륨이 아직 분석 서버에 인식되지 않았다. 10초 뒤 같은 상자를 다시 실행한다 |
