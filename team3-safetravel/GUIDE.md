# SafeTravel 3차 따라하기 가이드 (3조)

이 문서의 명령을 **위에서부터 순서대로 AWS CloudShell 에 붙여 넣으면** 시나리오 전체를 재현할 수 있다. 무엇을, 왜 하는지는 [SCENARIO.md](SCENARIO.md) 에 있다.

## 진행 지도

| 단계 | 하는 일 | 담당 | 걸리는 시간 |
|---|---|---|---|
| [0](#0단계--준비) | 콘솔 로그인, CloudShell 열기, 파일 내려받기 | 전원 | 3분 |
| [1](#1단계--인프라-만들기-cloudformation) | 인프라 만들기 (CloudFormation) | ① ② | 15분 |
| [2](#2단계--eks-내부-구성) | EKS 내부 구성 (Deployment · Service · HPA) | ③ | 1분 |
| [3](#3단계--평상시-확인) | 평상시 확인 (메인 화면, 긴급 정보 화면) | 전원 | 3분 |
| [4](#4단계--재난-발생-접속-폭주와-자동-확장) | 재난 발생: 접속 폭주와 자동 확장 | ② ③ | 8분 |
| [5](#5단계--공격-재현과-탐지-waf-count) | 공격 재현과 탐지 (WAF Count) | ① ④ | 3분 |
| [6](#6단계--차단-waf-block) | 차단 (WAF Block) | ① ④ | 3분 |
| [7](#7단계--장애-복구) | 장애 복구 (서버 · Pod) | ② ③ | 5분 |
| [8](#8단계--데이터-보호-확인) | 데이터 보호 확인 | ② | 2분 |
| [9](#9단계--전체-삭제) | 전체 삭제 | 전원 | 20분 |

담당: ① 네트워크·보안(손영서, 혜진) · ② 서버·데이터(박유진, 최성림) · ③ 컨테이너(김만수) · ④ SOC(최준일)

> 💰 리소스를 켜 두는 동안 **시간당 약 0.5달러**(약 700원)가 나간다. 실습이 끝나면 반드시 [9단계](#9단계--전체-삭제)로 모두 지운다.

---

## 0단계 · 준비

1. **관리자 권한이 있는 사용자**로 AWS 콘솔에 로그인한다. IAM 역할과 EKS 를 만들 수 있어야 한다.
2. 오른쪽 위 리전을 **아시아 태평양(서울) ap-northeast-2** 로 바꾼다.
3. 위쪽 검색창 오른쪽의 **CloudShell 아이콘(`>_`)** 을 누른다. 아래와 같은 터미널이 열린다.
4. 실습 파일을 내려받는다.

```bash
curl -L https://github.com/kimjhtlzk/hannctl_mentoring/archive/refs/heads/main.tar.gz | tar xz --strip-components=1 hannctl_mentoring-main/team3-safetravel
cd team3-safetravel
ls
```

**정상이면** `GUIDE.md  SCENARIO.md  cleanup.sh  eks-setup.sh  img  stack.yaml` 이 보인다.

> CloudShell 은 20~30분 동안 입력이 없으면 연결이 끊긴다. 다시 열었을 때는 `cd team3-safetravel && source ~/team3.env` 만 실행하면 이어서 진행할 수 있다(2단계 이후).

---

## 1단계 · 인프라 만들기 (CloudFormation)

**담당** ① 네트워크·보안, ② 서버·데이터

`stack.yaml` 한 파일로 VPC, ALB, WAF, EC2 Auto Scaling, RDS, Secrets Manager, EKS 클러스터·노드 그룹을 한 번에 만든다. 모든 리소스에는 `Project=hannctl`, `hannctl:scenario=team3` 태그가 붙는다.

```bash
aws cloudformation create-stack --stack-name hannctl-team3 \
  --template-body file://stack.yaml --capabilities CAPABILITY_NAMED_IAM \
  --tags Key=Project,Value=hannctl Key=hannctl:scenario,Value=team3
```

**정상이면** `"StackId": "arn:aws:cloudformation:ap-northeast-2:…:stack/hannctl-team3/…"` 가 출력된다.

만들어지는 과정은 콘솔에서 본다. **CloudFormation → 스택 → hannctl-team3 → 이벤트** 탭을 열면 리소스가 하나씩 만들어지는 모습이 보인다. 가장 오래 걸리는 것은 **EKS 클러스터(약 10분)** 와 **RDS(약 7분)** 이고, 둘은 동시에 만들어진다.

다 만들어질 때까지 기다린다(약 13~15분).

```bash
aws cloudformation wait stack-create-complete --stack-name hannctl-team3 && echo "인프라 생성 완료"
```

**정상이면** `인프라 생성 완료` 가 출력되고, 콘솔의 스택 상태가 **CREATE_COMPLETE** 가 된다.

---

## 2단계 · EKS 내부 구성

**담당** ③ 컨테이너

`eks-setup.sh` 가 kubectl 을 클러스터에 연결하고, 긴급 정보 화면을 위한 **Deployment · Service · HPA** 와 재난 재현용 **부하 발생기**를 만든 뒤, 노드 그룹을 ALB 에 연결한다.

```bash
bash eks-setup.sh
source ~/team3.env && echo $ALB
```

**정상이면** 마지막에 다음이 보인다.

- 노드 2대가 `Ready`
- `deployment.apps/emergency 2/2`, `service/emergency NodePort 80:30080/TCP`, `horizontalpodautoscaler.autoscaling/emergency … 2 8 2`
- 대상 그룹 표에 노드 2대가 `healthy`
- `메인 화면 → HTTP 200`, `긴급 정보 화면 → HTTP 200`
- 마지막 줄에 서비스 주소 `http://hannctl-team3-alb-….ap-northeast-2.elb.amazonaws.com`

---

## 3단계 · 평상시 확인

**담당** 전원

`echo $ALB` 로 나온 주소를 **내 PC 의 브라우저**에 붙여 넣는다.

**메인 화면** — 출국 전 사용자가 보는 화면. 체크리스트는 RDS 에서 읽어 온 것이다. 새로고침할 때마다 **응답한 서버**가 바뀐다(ALB 가 두 서버에 번갈아 보냄).

**긴급 정보 화면** — 메인 화면의 빨간 버튼을 누르거나 주소 끝에 `/emergency/` 를 붙인다. 아래쪽 **이 화면을 보낸 Pod** 에 EKS 의 Pod 이름이 나온다.

CloudShell 에서도 같은 것을 확인할 수 있다.

```bash
for i in 1 2 3 4; do curl -s $ALB/ | grep -o 'i-[0-9a-f]*' | head -1; done
for i in 1 2 3 4; do curl -s $ALB/emergency/pod; done
```

**정상이면** 첫 명령은 서로 다른 EC2 인스턴스 ID 2개가 번갈아, 두 번째 명령은 `emergency-…` Pod 이름 2개가 번갈아 나온다.

---

## 4단계 · 재난 발생: 접속 폭주와 자동 확장

**담당** ③ 컨테이너(Pod 확장), ② 서버·데이터(서버 확장)

지진 소식에 여행자와 가족이 몰리는 상황을 **부하 발생기**로 재현한다. 부하 발생기 Pod 3개가 긴급 정보 화면과 메인 화면에 쉬지 않고 요청을 보낸다.

```bash
kubectl -n safetravel scale deploy loadgen --replicas=3
kubectl -n safetravel get hpa emergency -w
```

`-w` 는 바뀔 때마다 한 줄씩 새로 출력한다. **정상이면** `cpu:` 값이 50% 를 넘고, `REPLICAS` 가 **2 → 4 → 6 → 8** 로 늘어난다(약 2분). 8 이 되면 `Ctrl + C` 로 멈춘다.

```bash
kubectl -n safetravel get pods -l app=emergency -o wide
```

늘어난 Pod 들이 노드 2대에 나뉘어 `Running` 인 것을 확인한다.

이제 **EC2 웹 서버**를 본다. 서버는 CPU 평균 40% 를 넘는 상태가 몇 분 이어져야 늘어난다. 아래 명령을 1분마다 실행해 본다.

```bash
aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names hannctl-team3-web-asg \
  --query 'AutoScalingGroups[0].{목표:DesiredCapacity,현재:length(Instances)}' --output table
```

**정상이면** 부하를 건 지 약 4~5분 뒤 `목표` 가 **2 → 4** 로 바뀌고, 새 서버가 준비되면 `현재` 도 4 가 된다. 콘솔의 **EC2 → Auto Scaling 그룹 → hannctl-team3-web-asg → 활동** 탭에서도 "Launching a new EC2 instance" 기록을 볼 수 있다.

> **비교 포인트**: Pod 는 약 2분 안에 8개가 되었지만, 서버는 판단에만 4분 이상 걸리고 새 서버가 부팅하는 시간이 더 든다. 접속이 가장 몰리는 긴급 정보 화면을 EKS 로 분리한 이유다.

확인이 끝나면 부하를 멈춘다.

```bash
kubectl -n safetravel scale deploy loadgen --replicas=0
```

Pod 는 1~2분 뒤 2개로, 서버는 약 15분 뒤 2대로 자동으로 줄어든다. 기다리지 않고 다음 단계로 넘어가도 된다.

---

## 5단계 · 공격 재현과 탐지 (WAF Count)

**담당** ① 네트워크·보안(공격 재현), ④ SOC(탐지)

처음 WAF 는 **Count 모드**다. 규칙에 걸린 요청을 기록만 하고 통과시킨다.

**SQL Injection · XSS** — 검색창에 DB 조작 문구와 스크립트를 넣는다.

```bash
curl -s -o /dev/null -w "SQL Injection → %{http_code}\n" "$ALB/search?q=%27%20OR%201%3D1--"
curl -s -o /dev/null -w "XSS → %{http_code}\n" "$ALB/search?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E"
```

**정상이면** 둘 다 `200`. 공격 요청이 웹 서버까지 도달했다는 뜻이다.

**로그인 무차별 대입** — 같은 IP 에서 1초에 한 번씩 60번 로그인을 시도한다(약 1분).

```bash
for i in $(seq 1 60); do curl -s -o /dev/null -w "%{http_code}\n" -X POST "$ALB/login" -d "user=admin&pw=guess$i"; sleep 1; done | sort | uniq -c
```

**정상이면** `60 401`. 웹 서버가 60번 모두 "로그인 실패"를 응답했다. WAF 는 막지 않았다.

**SOC 탐지** — 1분쯤 지나면 WAF 로그가 CloudWatch Logs 에 쌓인다. `waflog` 는 최근 10분 동안 WAF 규칙에 걸린 요청을 규칙·IP·주소별로 세어 준다(2단계에서 `~/team3.env` 에 만들어 둔 명령).

```bash
waflog
```

**정상이면** 다음과 비슷하게 나온다.

```
     40 탐지(COUNT)   Login-RateLimit   (내 IP)   POST   /login
      1 탐지(COUNT)   AWS-SQLiRules     (내 IP)   GET    /search
      1 탐지(COUNT)   AWS-CommonRules   (내 IP)   GET    /search
```

- `Login-RateLimit` — 같은 IP 가 1분에 20번 넘게 로그인을 시도해 걸렸다. WAF 가 요청 수를 세는 데 시간이 걸려 처음 20번쯤은 기록되지 않는다.
- `AWS-SQLiRules` — SQL Injection, `AWS-CommonRules` — XSS 를 탐지했다.
- 모두 **탐지(COUNT)**: 걸렸지만 통과시켰다는 뜻이다. 이 결과가 차단을 결정하는 근거가 된다.

콘솔에서는 **WAF & Shield → Web ACLs → (리전: 서울) hannctl-team3-waf → Overview** 에서 규칙별로 걸린 요청 그래프와 샘플 요청을 볼 수 있다.

---

## 6단계 · 차단 (WAF Block)

**담당** ① 네트워크·보안(차단 전환), ④ SOC(차단 확인)

SOC 의 탐지 결과를 근거로 WAF 를 **Block 모드**로 바꾼다. 같은 템플릿에서 `WafMode` 값만 바꿔 스택을 업데이트한다(약 1분).

```bash
aws cloudformation update-stack --stack-name hannctl-team3 --use-previous-template \
  --capabilities CAPABILITY_NAMED_IAM --parameters ParameterKey=WafMode,ParameterValue=Block
aws cloudformation wait stack-update-complete --stack-name hannctl-team3 && echo "WAF 차단 모드 적용 완료"
```

같은 공격을 다시 보낸다.

```bash
curl -s -o /dev/null -w "SQL Injection → %{http_code}\n" "$ALB/search?q=%27%20OR%201%3D1--"
curl -s -o /dev/null -w "XSS → %{http_code}\n" "$ALB/search?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E"
curl -s -o /dev/null -w "정상 검색 → %{http_code}\n" "$ALB/search?q=japan"
for i in $(seq 1 60); do curl -s -o /dev/null -w "%{http_code}\n" -X POST "$ALB/login" -d "user=admin&pw=guess$i"; sleep 1; done | sort | uniq -c
```

**정상이면**

- SQL Injection, XSS → `403` (WAF 가 막아 웹 서버에 도달하지 않음)
- 정상 검색 → `200` (정상 사용자는 영향 없음)
- 로그인 시도 → 앞쪽 약 20~40번은 `401`, 그 뒤로는 `403`. WAF 가 "1분에 20번 초과"를 확인한 순간부터 그 IP 의 로그인 요청을 막는다.

정상 사용자의 화면도 확인한다.

```bash
curl -s -o /dev/null -w "메인 화면 → %{http_code}\n" $ALB/
curl -s -o /dev/null -w "긴급 정보 → %{http_code}\n" $ALB/emergency/
```

**정상이면** 둘 다 `200`. 1분쯤 뒤 SOC 가 다시 확인한다.

```bash
waflog 3
```

**정상이면** 최근 3분 기록에 **차단(BLOCK)** 줄이 나온다(`AWS-SQLiRules`, `AWS-CommonRules`, `Login-RateLimit`).

---

## 7단계 · 장애 복구

**담당** ② 서버·데이터(서버 장애), ③ 컨테이너(Pod 장애)

**서버 장애** — 웹 서버 한 대를 강제로 종료하고, 그동안 메인 화면이 계속 응답하는지 1초마다 확인한다(30초).

```bash
VICTIM=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names hannctl-team3-web-asg \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)
aws ec2 terminate-instances --instance-ids $VICTIM --query 'TerminatingInstances[0].CurrentState.Name' --output text
for i in $(seq 1 30); do printf '%s ' "$(curl -s -m 3 -o /dev/null -w '%{http_code}' $ALB/)"; sleep 1; done; echo
```

**정상이면** 거의 모두 `200` 이고, 종료 직후 몇 초 동안만 `502` 나 `000`(응답 없음)이 한두 번 섞인다. ALB 가 5초마다 상태 검사를 해서 죽은 서버를 알아채기 전까지 그 서버로 간 요청만 실패한 것이다. 그 뒤로는 남은 서버가 모두 응답한다.

몇 분 뒤 Auto Scaling 이 서버 수를 다시 맞췄는지 확인한다.

```bash
aws autoscaling describe-scaling-activities --auto-scaling-group-name hannctl-team3-web-asg \
  --max-items 2 --query 'Activities[].[StatusCode,Description]' --output table
```

**정상이면** `Terminating EC2 instance: (종료한 ID)` 다음에 `Launching a new EC2 instance` 가 보인다.

**Pod 장애** — 긴급 정보 Pod 하나를 지운다.

```bash
kubectl -n safetravel delete $(kubectl -n safetravel get pods -l app=emergency -o name | head -1)
kubectl -n safetravel get pods -l app=emergency
```

**정상이면** 지운 Pod 대신 `AGE` 가 몇 초인 새 Pod 가 이미 `Running` 이다. Deployment 가 Pod 개수를 지키기 위해 바로 새로 만든 것이다.

---

## 8단계 · 데이터 보호 확인

**담당** ② 서버·데이터

```bash
aws rds describe-db-instances --db-instance-identifier hannctl-team3-db \
  --query 'DBInstances[0].{인터넷공개:PubliclyAccessible,서브넷그룹:DBSubnetGroup.DBSubnetGroupName}' --output table
aws ec2 describe-security-groups --filters Name=group-name,Values=hannctl-team3-db-sg,hannctl-team3-web-sg \
  --query 'SecurityGroups[].{이름:GroupName,ID:GroupId,허용포트:IpPermissions[0].FromPort,허용출발지:IpPermissions[0].UserIdGroupPairs[0].GroupId}' --output table
aws secretsmanager describe-secret --secret-id hannctl-team3-db --query '{이름:Name,설명:Description}' --output table
```

**정상이면**

- RDS `인터넷공개` 가 `False`, 서브넷 그룹이 `hannctl-team3-db-subnets` (인터넷 경로가 없는 DB 서브넷)
- `hannctl-team3-db-sg` 의 허용 출발지가 **`hannctl-team3-web-sg` 의 ID** 와 같다 → 웹 서버만 DB 에 접속할 수 있다
- `hannctl-team3-web-sg` 는 80 포트만 열려 있다(SSH 22 없음)
- 비밀값은 이름과 설명만 보이고 비밀번호는 출력되지 않는다

---

## 9단계 · 전체 삭제

**담당** 전원 (마지막에 한 명이 실행)

```bash
bash cleanup.sh
```

노드 그룹과 ALB 의 연결을 풀고, CloudFormation 스택을 지운 뒤(약 15~20분), 태그와 이름으로 남은 리소스가 없는지 확인한다.

**정상이면** 마지막에 모든 항목이 `0` 이고 `모든 리소스가 삭제되었습니다. 더 이상 요금이 나가지 않습니다.` 가 출력된다.

---

## 문제 해결

| 증상 | 해결 |
|---|---|
| `create-stack` 에서 `AlreadyExistsException` | 이미 스택이 있다. 콘솔에서 상태를 확인하고, 실패한 스택이면 `bash cleanup.sh` 후 다시 만든다 |
| 스택이 `ROLLBACK_COMPLETE` | 콘솔 **이벤트** 탭에서 `CREATE_FAILED` 의 사유를 확인한다. 권한 부족이 가장 흔하다(관리자 권한으로 다시 로그인). `bash cleanup.sh` 후 다시 만든다 |
| `eks-setup.sh` 가 "스택 상태가 … 입니다" 로 멈춤 | 1단계가 아직 끝나지 않았다. `CREATE_COMPLETE` 가 된 뒤 다시 실행한다 |
| 메인 화면이 `502` | 웹 서버가 아직 준비 중이다(생성 직후 1~2분). 잠시 뒤 다시 연다 |
| `$ALB` 가 비어 있음, `waflog: command not found` | CloudShell 을 다시 열었다. `cd team3-safetravel && source ~/team3.env` |
| 다른 조원이 `kubectl` 을 쓰면 `Unauthorized` | 스택을 만든 사람만 클러스터 관리자다. 스택을 만든 사람이 아래 명령으로 조원을 추가한다 |
| `waflog` 결과가 비어 있음 | WAF 로그는 1분쯤 늦게 쌓인다. 잠시 뒤 다시 실행하거나 `waflog 30` 처럼 시간을 늘린다 |

다른 조원을 EKS 관리자로 추가하기 (조원의 IAM 사용자 ARN 을 넣는다):

```bash
ARN=arn:aws:iam::(계정번호):user/(조원 IAM 사용자 이름)
aws eks create-access-entry --cluster-name hannctl-team3-eks --principal-arn $ARN
aws eks associate-access-policy --cluster-name hannctl-team3-eks --principal-arn $ARN \
  --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy --access-scope type=cluster
```
