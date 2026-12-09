[English](README.md) | **한국어**

# Sony Tether

Sony Tether는 오래된 소니 미러리스 카메라를 Wi-Fi로 안드로이드 폰에 연결해 줍니다. **PlayMemories Camera Apps**를
돌릴 수 있는 카메라 중 하나인 **Sony α6500 (ILCE-6500)**에 맞춰 만들었습니다. 두 부분으로 되어 있습니다. 하나는
**Tether Cam**으로, 카메라 자체의 안드로이드 기반 플랫폼에 사이드로드하는 앱입니다. 라이브 뷰, 카메라 조작, 새로 찍은
사진을 작은 HTTP API로 내보냅니다. 다른 하나는 폰용 Flutter 앱인 **Tether**입니다. 네트워크에서 카메라를 찾아내고,
촬영 보조 기능이 있는 라이브 뷰, 노출 다이얼이 달린 원격 셔터, 카메라의 Fn 설정, 타이머·인터벌·브라케팅 작업을
제공합니다. 사진을 찍자마자 내려받아 폰 갤러리에 저장하고, 이미 받은 사진은 메모리 카드에서 지울 수도 있습니다.
저장소에는 카메라를 리버스 엔지니어링할 때 쓴 작은 연구용 도구 몇 가지와, 폰을 카메라에 갖다 대면 Tether가 열리게
하는 NFC 중계 앱(선택 사항)도 들어 있습니다.

> 상태: α6500 한 대와 안드로이드 폰 한 대에서 동작하는 개인 프로젝트입니다. 일부 기능은 실험 단계입니다
> ([제한 사항](#호환성과-제한-사항) 참고). 카메라 화면과 폰 앱 화면은 한국어입니다.


## 만든 이유

α6500은 2016년에 나와 이제 거의 10년이 된 카메라지만, 여전히 성능이 아주 좋습니다. 낡은 건 카메라를 둘러싼
나머지입니다. 소니 공식 원격 앱은 연결도 느리고 라이브 뷰가 뜨는 것도 느리며, 사진을 폰으로 옮기는 데 한참 걸리고,
연결해 봐야 할 수 있는 게 별로 없습니다. Sony Tether는 이걸 고치려고 시작했습니다. 폰으로 촬영할 수 있는 빠른
테더링, 그리고 카메라에서 나오는 사진을 제대로 관리하는 방법입니다.

## 특징

- **사진이 중복되지 않습니다.** 테더링 중에 찍은 사진은 폰 앱으로만 가서 `Pictures/Tether` 앨범 하나에 바로
  들어갑니다. 그 전에 찍은 사진은 *사용자가* SD 카드 탭에서 가져오기로 고를 때까지 SD 카드에 그대로 있습니다. 그래서
  같은 사진이 여기저기 두 번 저장되지 않습니다.
- **안전한 카드 정리.** 원본을 끝까지 받아서 이미 폰 갤러리에 들어간 사진만 카메라 카드에서 지웁니다. 잃어버릴
  걱정 없이 카드를 비울 수 있습니다.
- **빠른 전송.** 찍자마자 미리보기가 뜨고 원본이 뒤따라옵니다. 원본은 파일로 바로 받아 쓰고, Wi-Fi가 끊기면 자동으로
  다시 시도합니다.
- **EXIF를 한눈에.** 어느 사진에서든 두 손가락으로 밀면 조리개, 셔터, ISO, 노출 보정, 파일 크기가 보입니다. 카메라
  시계가 틀렸다면 원본 EXIF의 촬영 시각을 고칠 수 있습니다.
- **Recipe Lab 레시피 표시.** [Recipe Lab Plus](https://github.com/byxhe/recipe-lab-sony-pmca/tree/feat/artist-tag)
  (적용한 레시피 이름을 카메라의 Photographer 항목에 써 주는, 제가 만든 Recipe Lab 포크)로 찍은 사진이면, EXIF
  화면에 레시피 이름이 따로 한 줄로 나옵니다. 그 밖의 Photographer/Artist 값은 작성자로 표시됩니다.
- **갤럭시 갤러리와 연동.** 하트 버튼은 저장된 사진에 안드로이드 자체의 *즐겨찾기* 표시를 붙입니다. 그래서 앱 안에서만이
  아니라 삼성 갤러리(그리고 시스템 표시를 쓰는 다른 갤러리)에서도 즐겨찾기로 보입니다.
- **폰에서 쓰는 제대로 된 촬영 도구.** 포커스 피킹, 제브라, 파형, 벡터스코프, 폴스 컬러가 있는 라이브 뷰, 노출
  다이얼, 카메라의 Fn 설정, 그리고 카메라가 직접 실행하는 타이머·인터벌·브라케팅 작업.
- **알아서 다시 연결.** 앱이 카메라를 자동으로 찾고 백그라운드에서도 연결을 유지합니다. NFC 태그(선택 사항)를 쓰면
  갖다 대기만 해도 다시 열립니다.

---

## 기능

### Tether Cam (`camera-app/`, 카메라에서 실행)

**연결**
- 카메라가 Wi-Fi 네트워크(보통 폰의 핫스팟)에 접속합니다. 카메라의 Wi-Fi 설정에서 한 번만 등록하면 되고, 이 설정은
  앱의 Fn 메뉴에서 열 수 있습니다. 그다음부터는 카메라가 알아서 다시 접속합니다.
- 1초마다 UDP 포트 47800으로 자기 정보를 브로드캐스트합니다(`SONYTETHER 1 <ip> 8080 <model>`). 그래서 IP 주소를
  입력하지 않아도 폰이 카메라를 찾습니다.
- 포트 8080에서 HTTP 서버를 돌립니다(API는 아래 참고). `/`에는 라이브 뷰와 셔터 버튼이 있는 간단한 브라우저 테스트
  페이지도 있습니다.
- 플랫폼 이름 대신 실제 모델명(`ILCE-6500`)을 알려 주고, 앱이 화면에서 나가면 Wi-Fi 상태를 원래대로 되돌려 놓습니다.

**라이브 뷰**
- 카메라의 `YUVPlaneExtractor`가 하드웨어로 인코딩한 JPEG 프레임: 640×424, 약 20–25fps, MJPEG
  (`multipart/x-mixed-replace`)로 전송.
- 라이브 뷰는 누군가 보고 있을 때만 돌아가고, 카메라가 촬영하는 동안에는 잠시 멈추며, 사진을 내려받는 동안에는 사진에
  대역폭을 주려고 5fps로 낮춥니다.

**사진 전달**
- 새로 찍은 사진은 줄 단위 JSON 이벤트 스트림(`/events`)으로 알립니다. 이벤트마다 순번이 붙습니다. 앱이 같은 실행
  중에 다시 연결한 폰은 놓친 이벤트(최근 50개까지)를 받으므로, 연결이 끊긴 사이에 찍은 사진도 제대로 사진으로
  도착합니다.
- 별도의 감시 장치가 2초마다 가장 최근 DCIM 폴더를 확인합니다. 카메라의 "저장 완료" 콜백이 가끔 알려 주지 않는
  사진을 이걸로 잡아냅니다.
- 카메라는 사진마다 세 가지 크기를 내줄 수 있습니다. **원본** JPG/ARW, JPG의 MPF 색인에서 잘라 낸 **약 1616×1080
  미리보기**(없으면 카메라 자체의 스크린네일 사용), **160×120 EXIF 썸네일**입니다. 작은 미리보기는 거의 바로 폰에
  뜨고, 원본이 뒤따라옵니다.
- `/list`는 카드에 있는 사진을 최신순으로, JPG와 ARW를 짝지어 보여 줍니다. 그래서 폰에서 카드를 둘러보고 예전 사진을
  가져올 수 있습니다.

**카드 정리**
- 폰은 안전하게 받은 사진을 지워 달라고 카메라에 요청할 수 있습니다. 삭제는 카메라 자체의 이미지 데이터베이스
  (`AvindexStore`)를 거치므로 카메라 재생 화면과 어긋나지 않습니다.
- 요청은 검증을 거치고(파일 크기가 맞아야 함), 전원을 꺼도 남는 대기열에 저장되며, 카메라가 닫혀 있고 쉬고 있을 때만
  실행됩니다. RAW 파일이 있는 사진은 사용자가 직접 지우지 않는 한 건드리지 않습니다.

**원격 조작**
- 셔터: 자동 초점을 잡은 뒤 한 장 촬영.
- 노출: 조리개와 셔터 속도를 한 단계씩 조절합니다(가능한 범위는 P/A/S/M 모드 다이얼에 따라 다름). ISO, 노출 보정,
  화이트 밸런스는 카메라가 지원하는 목록에서 고릅니다.
- Fn 설정: 초점 모드, 초점 영역, 측광, 드라이브, 화이트 밸런스, DRO, 사진 효과, 그리고 무음 촬영. HTTP로 읽고 바꿀 수
  있습니다.
- *카메라에서* 실행되는 촬영 작업이라 폰 연결이 끊겨도 계속됩니다: 셀프타이머, 인터벌 촬영(장수 × 초), 노출
  브라케팅(3장 또는 5장, 노출 보정을 단계별로 바꾸고 끝나면 원래대로 복원).
- 원하는 지점 터치 초점과 수동 초점 미세 조정. `setFocusPoint`의 좌표 체계가 문서화되어 있지 않아서 둘 다
  **실험 단계**입니다.

**카메라 화면**
- 카메라 자체 화면을 본뜬 촬영 화면. DISP를 누르면 기본, 전체 정보, "뷰파인더용" 정보 패널이 차례로 바뀝니다. 화면에는
  3분할 격자와 초점 프레임(초점 잡는 중에는 흰색, 고정되면 초록색, 실패하면 빨간색)이 있습니다.
- 카메라의 커스텀 키 설정(`Settings.getKeyFunction`으로 읽음)을 그대로 써서, 버튼이 카메라 자체 촬영 모드에서와 똑같이
  동작합니다. 설정이 바뀌면 카메라 자체 화면처럼 아래쪽 띠에 표시됩니다.
- 앱 자체 항목이 들어간 Fn 메뉴: 뷰파인더/모니터 전환, 무음 촬영, 격자, 상세 로그, Wi-Fi 설정, 읽기 전용 설정 스캔,
  종료.
- 카메라의 "활성 디스플레이" 설정을 써서 뷰파인더와 모니터를 오가는 버튼. 앱을 닫으면 원래 설정으로 돌아갑니다.
- 카메라 터치스크린을 누르면 초점 위치가 옮겨집니다(**실험 단계**).
- 그림(측광, 초점 영역, 드라이브 아이콘)은 모두 앱이 직접 그린 것입니다. 소니 그래픽은 쓰지 않았습니다. 펌웨어 글꼴에
  한글이 없어서, 한글은 함께 넣은 Noto Sans KR 일부 글자로 그립니다.
- 진단 로그는 메모리 카드가 아니라 앱 내부 저장 공간에 남기고, `/log`로 볼 수 있습니다. 저장 공간 상태는 `/status`와
  `/files`로 확인합니다.

### Tether 폰 앱 (`phone-app/`, Flutter, Android)

**연결**
- UDP 비컨을 들어서 카메라를 찾습니다. 폰 자체 핫스팟에서는 브로드캐스트가 항상 전달되지는 않기 때문에, 동시에 폰의
  /24 서브넷을 훑으며 `:8080/info`도 찾아봅니다.
- 알아서 다시 연결합니다. 이벤트 스트림이 25초 동안 조용하면 연결이 끊긴 것으로 보고 다시 엽니다.
- 웨이크 록과 Wi-Fi 록을 건 포그라운드 서비스가 앱이 백그라운드에 있을 때도 연결을 유지합니다.
- NFC를 켜 두면, 앱이 열려 있을 때 폰을 카메라에 갖다 대는 것만으로 다시 연결됩니다.

**촬영**
- 카메라가 작업 중일 때 진행 상황을 보여 주는 큰 셔터 버튼.
- 모드, 셔터, 조리개, ISO, 노출 보정을 보여 주는 Capture One 스타일의 카메라 카드. 값은 햅틱 눈금이 있는 끌어서 돌리는
  다이얼 눈금자로 맞추거나 바로 고를 수 있습니다. 모드 글자를 누르면 모드 다이얼이 허용하는 범위에서 P/A/S/M을
  바꿉니다.
- 카메라의 Fn 설정을 카메라와 같은 그림과 이름의 타일로 보여 주고, 무음 촬영 토글도 있습니다.
- 셀프타이머, 인터벌, 브라케팅, 수동 초점 미세 조정을 모은 촬영 시트. 모두 카메라에서 실행됩니다.

**라이브 뷰**
- MJPEG 라이브 뷰. 터치 초점(실험 단계)과 전체 화면 모드가 있습니다.
- 폰에서 계산하는 촬영 보조 기능: 격자, 히스토그램, 포커스 피킹, 제브라, 파형, 벡터스코프(스킨톤 라인 포함), 폴스
  컬러, EL Zone 스톱, 크롭 마스크(1:1, 4:5, 16:9, 2.39:1).
- 전체 화면에서 쓸 수 있는 반투명 플로팅 셔터(선택 사항). 아무 데나 끌어다 놓을 수 있고 위치를 기억합니다.

**사진**
- 새로 찍은 사진은 먼저 약 1616px 미리보기로 뜨고, 그다음 원본을 내려받습니다. 원본은 파일로 바로 받아 쓰고, 끊기면
  다시 시도하며, 취소할 수도 있습니다. 진행 표시줄에 남은 예상 시간이 나옵니다.
- 자동 저장을 켜면 원본을 폰 갤러리의 `Pictures/Tether` 앨범에 복사합니다. 받은 사진 목록은 디스크에 저장되므로 연결이
  끊기거나 앱을 다시 켜도 남아 있습니다.
- 사진 보기 화면: 두 손가락으로 확대하고 옆으로 밀어 사진을 넘깁니다. 두 손가락으로 밀면 촬영 정보(조리개, 셔터, ISO,
  노출 보정, 파일 크기 등)가 나옵니다. 가장 최신 사진을 보고 있을 때는 새로 도착한 사진이 화면을 이어받습니다.
- 별점(0–5)은 앱 안에 저장됩니다. 하트는 갤러리에 저장된 사진에 안드로이드 자체의 *즐겨찾기* 표시를 붙입니다.
- **촬영 시각 수정:** 카메라 시계가 틀렸다면 원본의 EXIF `DateTime`, `DateTimeOriginal`, `DateTimeDigitized` 값을
  그 자리에서 고쳐 쓸 수 있습니다. 값의 길이가 그대로라 파일의 다른 부분은 전혀 움직이지 않습니다.
- 탭 두 개짜리 갤러리. **Tether 사진**은 받은 사진 전부를 보여 줍니다. **SD 카드**는 카메라 카드의 모든 사진을
  보여 줍니다(마지막 목록을 캐시해 두므로 카메라가 없어도 둘러볼 수 있음). 밀어서 넘기는 미리보기와 예전 사진
  가져오기를 지원합니다.
- 끌어서 고르는 격자(사진 위를 옆으로 민 다음 아무 방향으로나 움직임)로 여러 장을 한꺼번에 가져오거나 지울 수
  있습니다.
- **카드 정리:** 원본이 폰에 안전하게 있고, 갤러리에 저장됐고, 끝까지 받았고, JPG만 있는 사진만 카메라 카드에서
  지웁니다. 사진을 직접 골라 지울 수도 있습니다.

**화면 구성과 디자인**
- 세로와 가로 방향에 각각 따로 맞춘 화면 구성. 폴더블 폰(커버 화면과 안쪽 화면)에 맞춰 다듬었습니다. 가로 화면은 전체
  화면이고 카메라 펀치홀 아래까지 그립니다.
- 테마 두 가지: *Basic*(플랫)과 *Liquid Glass*(현재 사진을 흐리게 깐 위에 반투명 유리 패널).

### 보조 도구와 연구용 도구

| 구성 요소 | 실행 위치 | 하는 일 |
|---|---|---|
| `camera-probe/` (Tether Probe) | 카메라 | 카메라에서 라이브 뷰 프레임을 꺼내는 여러 방법을 시험합니다. 기본 `Camera` 미리보기 콜백, 인코더 옵션을 바꾼 `YUVPlaneExtractor`, `CameraSequence` 미리보기 시퀀스입니다. 시도마다 프레임 속도와 크기를 기록합니다. 프레임은 지연 시간 측정용 시계 페이지와 함께 MJPEG로 내보냅니다(`/`, `/stream`, `/frame.jpg`, `/log`, `/status`). Tether Cam이 쓰는 라이브 뷰 설정은 이걸로 찾았습니다. |
| `slot-finder/` (Slot Finder) | 카메라 | Recipe Lab의 네이티브 라이브러리를 써서 카메라 내부 설정 저장소를 훑는 **읽기 전용** 스캐너입니다. ENTER를 누르면 읽을 수 있는 모든 슬롯에서 표시 문자열을 찾고 스냅샷을 찍습니다. DOWN을 누르면 다시 훑어서 바뀐 슬롯을 모두 보여 줍니다. 저작권 정보 같은 메뉴 항목 뒤에 있는 슬롯을 찾는 데 썼습니다. 결과는 카드의 `TETHSLOT/LOG.TXT`에 남습니다. 슬롯에 쓰는 일은 절대 없습니다. |
| `nfc-relay/` (Tether NFC) | 폰 | α6500의 NFC 태그는 소니 Imaging Edge Mobile(`com.sony.playmemories.mobile`)만 엽니다. 이 작은 대체 앱은 같은 패키지 이름을 써서 태그를 받아 대신 Tether를 엽니다. Imaging Edge Mobile과 함께 설치할 수 없습니다. 선택 사항이며 개인용입니다. |
| `ui-deck/` | 데스크톱 | 디자인 도구. `build.js`는 폰 앱 화면을 실제 dp 비율 그대로 편집 가능한 PowerPoint 덱으로 만듭니다(`pptxgenjs`와, 포함되지 않은 테마 도우미가 필요). `fixfont.py`는 만들어진 덱의 한글 글꼴을 고칩니다. `ios27-mockup.html`은 Liquid Glass 테마의 정적 목업입니다. |
| `research/` | — | 화면 구성 참고용 스크린샷(세로 폰, 가로로 눕힌 작은 폰, 가로로 눕힌 태블릿). |
| `libs/` | 빌드 | OpenMemories 프레임워크의 `stubs.jar`와 `framework.jar`. 소니 카메라 API를 컴파일할 때만 대신하는 파일이며, 실제 클래스는 카메라가 제공합니다. |
| `install-camera-app.sh` | macOS | Sony-PMCA-RE로 USB를 통해 카메라에 APK를 설치합니다. |

---

## 구조

```mermaid
flowchart LR
  subgraph Camera["Sony α6500 (PlayMemories Camera Apps platform)"]
    TC["Tether Cam<br/>HTTP :8080 + UDP beacon :47800"]
    FW["Camera firmware APIs<br/>(CameraEx, YUVPlaneExtractor,<br/>AvindexStore, settings store)"]
    TC <--> FW
  end
  subgraph Phone["Android phone"]
    APP["Tether (Flutter)"]
    SVC["Foreground service<br/>(wake + Wi-Fi lock)"]
    GAL["Gallery: Pictures/Tether"]
    RELAY["Tether NFC relay (optional)"]
    APP --- SVC
    APP --> GAL
  end
  TC -- "UDP broadcast: SONYTETHER 1 ip port model" --> APP
  APP -- "HTTP: /events (NDJSON), /live (MJPEG),<br/>/file, /preview, /thumb, /list, control" --> TC
  Camera -. "NFC tag touch" .-> RELAY
  RELAY -. "opens" .-> APP
```

모든 통신은 같은 Wi-Fi 네트워크(보통 폰의 핫스팟) 위에서 평범한 HTTP/1.0으로 이루어집니다. 클라우드 서비스도, 소니
앱도, PTP도 쓰지 않습니다. USB는 카메라 앱을 설치할 때 한 번만 씁니다.

### 카메라 HTTP API (포트 8080)

| 엔드포인트 | 용도 |
|---|---|
| `GET /info` | 카메라 정보 JSON: 모델, 앱 버전, IP, SSID, 라이브 뷰 시청자 수 |
| `GET /events[?after=&boot=]` | 계속 열려 있는 NDJSON 이벤트 스트림(`hello`, `photo`, 설정, 알림). 10초마다 `ping`을 보냅니다. 놓친 이벤트는 같은 실행 중이면 다시 보냅니다 |
| `GET /live` | MJPEG 라이브 뷰 |
| `GET /file?path=DCIM/…` | 카드에 있는 원본 파일 |
| `GET /preview?path=` | 저장된 사진의 약 1616×1080 미리보기 |
| `GET /thumb?path=` | 160×120 EXIF 썸네일 |
| `GET /list?limit=N` | 카드의 최신 사진 N장(JPG와 ARW 짝지음) |
| `GET /delete?path=&size=[&user=1]` | 카메라 이미지 데이터베이스를 통한 삭제를 대기열에 넣음 |
| `GET /shutter` | 자동 초점 후 촬영 |
| `GET /exposure[?op=]` | 노출 상태. `op` = `ap+ ap- ss+ ss- iso=N ev=N wb=NAME` |
| `GET /settings`, `GET /setting?kind=&value=` | 초점 모드, 영역, 측광, 드라이브, WB, DRO, 효과, 무음 읽기·변경 |
| `GET /timer?s=N`, `/interval?count=&sec=`, `/bracket?count=3\|5&step=`, `/stop`, `/job` | 카메라에서 실행되는 촬영 작업 |
| `GET /focus?x=&y=`, `GET /mf?d=-2..2` | 터치 초점과 수동 초점 미세 조정(실험 단계) |
| `GET /log`, `/status`, `/files` | 진단 |
| `GET /` | 브라우저 테스트 페이지 |

API에는 인증이 없습니다. 내 핫스팟처럼 믿을 수 있는 네트워크에서만 쓰세요.

---

## 저장소 구성

| 경로 | 내용 |
|---|---|
| `camera-app/` | Tether Cam: Java 소스(`src/com/sonytether/cam`), 매니페스트, 한글 글꼴 일부(`assets/fonts`, OFL), Recipe Lab 네이티브 라이브러리(`lib/armeabi`), `build.sh`, `tools/subset-font.py` |
| `phone-app/` | Tether: Flutter 앱(`lib/`), 안드로이드 호스트 코드(`android/`, Kotlin `MainActivity`와 `TetherService`), 위젯·단위 테스트(`test/`) |
| `camera-probe/` | Tether Probe: 라이브 뷰 추출 실험 |
| `slot-finder/` | Slot Finder: 읽기 전용 설정 저장소 스캐너 |
| `nfc-relay/` | Tether NFC: 폰용 NFC 태그 → Tether 중계 앱 |
| `libs/` | OpenMemories `stubs.jar` / `framework.jar` (컴파일 전용) |
| `ui-deck/` | 디자인 덱 생성기와 목업 |
| `research/` | 화면 구성 참고용 스크린샷 |
| `install-camera-app.sh` | 카메라 앱 설치 스크립트(macOS, Sony-PMCA-RE) |
| `CHANGES-pending.md` | 묶어서 반영할 UI 변경 작업 메모(한국어) |

---

## 빌드와 설치

서명 키, APK, 빌드 결과물은 들어 있지 않습니다. 각 빌드 스크립트가 처음 실행될 때 일회용 디버그 키스토어를 직접
만듭니다.

### 카메라 앱 (Tether Cam, Tether Probe, Slot Finder)

Recipe Lab과 같은 방식으로 Gradle 없이 빌드합니다: `aapt` → `javac --release 8` → `d8 --min-api 10` →
`zipalign` → v1 서명만. 카메라 플랫폼은 안드로이드 2.3 시절 것이라 v1 서명만 받아들입니다.

필요한 것:
- **build-tools 34.0.0**(`aapt`, `zipalign`, `apksigner`), **build-tools 36.0.0**(`d8.jar`용),
  **platform android-35**(`android.jar`)가 설치된 Android SDK
- `javac --release 8`을 지원하는 JDK와 `keytool`

```sh
cd camera-app && ./build.sh        # → camera-app/TetherCam.apk
cd camera-probe && ./build.sh      # → camera-probe/TetherProbe.apk
cd slot-finder && ./build.sh       # → slot-finder/SlotFinder.apk
```

경로는 `ANDROID_SDK`(기본값 `~/Library/Android/sdk`), `BUILD_TOOLS`, `D8_TOOLS`, `PLATFORM_JAR`로 바꿀 수
있습니다.

**카메라에 설치하기** (macOS):

```sh
zsh install-camera-app.sh camera-app/TetherCam.apk
```

처음 실행하면 [Sony-PMCA-RE](https://github.com/ma1co/Sony-PMCA-RE)를 `~/Sony-PMCA-RE`에 클론하고 파이썬 가상
환경을 만듭니다. git, python3, Homebrew의 `libusb`가 필요합니다. 카메라의 *USB 연결*을 *대용량 저장장치*로 맞추고
허브 없이 Mac에 바로 꽂으세요. 스크립트는 카메라 카드의 마운트를 풀고, 설치하는 동안 macOS의 사진 가져오기 서비스가
끼어들지 못하게 막은 뒤, `sudo`로 `pmca-console.py install`을 실행합니다(비밀번호를 물어봅니다). 앱은 카메라의
*애플리케이션 목록*에서 실행합니다.

다른 운영체제에서는 Sony-PMCA-RE를 직접 실행하세요: `pmca-console.py install -f TetherCam.apk`.

### 폰 앱 (Tether)

필요한 것: **Flutter SDK**(Dart ≥ 3.13)와 Android SDK. NDK 버전은 사용하는 Flutter 버전이 정하는 것을 따릅니다
(`flutter.ndkVersion`).

```sh
cd phone-app
flutter pub get
flutter test                       # unit and widget tests
flutter build apk --release        # or: flutter run
```

주요 패키지: `gal`(갤러리 저장), `exif`, `nfc_manager` / `ndef_record`, `shared_preferences`, `path_provider`.
안드로이드 프로젝트는 Flutter 기본 SDK 수준을 따릅니다. 일부 기능은 더 새로운 안드로이드 버전이 필요합니다. 즐겨찾기
표시는 Android 11 이상, 알림 권한 요청은 Android 13 이상에서 나옵니다. Flutter 템플릿에서 온 `ios/` 폴더가 있지만,
앱은 안드로이드에서만 빌드하고 써 봤습니다.

### NFC 중계 앱 (선택 사항)

```sh
cd nfc-relay && ./build.sh         # → nfc-relay/TetherNfcRelay.apk (min SDK 26)
adb install nfc-relay/TetherNfcRelay.apk
```

이 스크립트는 고정된 SDK 경로(`~/Library/Android/sdk`, build-tools 34.0.0과 36.0.0, android-35)를 씁니다. 두 앱이
패키지 이름을 같이 쓰기 때문에 Imaging Edge Mobile을 먼저 지워야 합니다.

### 사용법

1. 폰의 핫스팟을 켭니다. 카메라에서 Tether Cam을 실행하고 Fn 메뉴에서 Wi-Fi 설정을 열어 핫스팟에 접속합니다(처음 한
   번만).
2. 폰에서 Tether를 엽니다. 카메라를 알아서 찾고, 카메라 화면에 폰이 연결됐다고 나옵니다.
3. 카메라로 찍거나 폰에서 찍습니다. 미리보기와 원본이 차례로 폰에 나타나고, 자동 저장을 켜 두면 `Pictures/Tether`에
   저장됩니다.

---

## 호환성과 제한 사항

- **카메라:** PlayMemories Camera Apps를 지원하는 **Sony α6500**에서만 개발하고 테스트했습니다. 같은 플랫폼의 다른
  카메라(예: α6000, α6300, α7 II 시리즈)에서도 일부는 될 수 있지만 테스트하지 않았습니다. 기본 키 배정이나 다이얼별
  기능 같은 일부 기본값은 α6500 한 대의 설정을 따릅니다.
- **폰:** 안드로이드만 지원합니다. 화면 구성은 폴더블 폰에서 다듬었지만 다른 화면 크기에도 맞춰집니다.
- **언어:** 카메라 화면과 폰 앱 화면은 한국어로만 되어 있습니다. 코드 주석과 영어 README는 영어입니다.
- **실험 단계:** 터치 초점과 수동 초점 미세 조정(초점 위치 좌표가 정확히 맞지 않음), 카메라 자체 화면의 터치 입력,
  설정 저장소 스캔.
- **라이브 뷰**는 카메라 하드웨어 인코더가 앱에 내주는 수준이 한계입니다: 640×424, 약 20–25fps, 약간의 지연.
- **카드 정리**는 JPG만 있는 사진만 자동으로 지웁니다. RAW 파일이 있는 사진은 직접 지우지 않는 한 남겨 둡니다.
- 카메라 앱의 내부 저장 공간이 아주 작아서 로그는 크기 제한을 두고 잘라 냅니다.
- HTTP API는 인증도 암호화도 없습니다.
- 카메라에 서드파티 앱을 설치하는 것은 비공식 방법입니다. 언제든 막힐 수 있고, 최악의 경우 카메라를 초기화하거나
  수리를 맡겨야 할 수도 있습니다.

---

## 크레딧과 라이선스

- **OpenMemories framework** (ma1co) — `libs/stubs.jar`와 `libs/framework.jar`. 소니 카메라 API를 컴파일할 때
  대신하는 용도로 씁니다. MIT 라이선스, `libs/OPENMEMORIES-LICENSE.txt` 참고. <https://github.com/ma1co/OpenMemories-Framework>
- **Recipe Lab** 네이티브 설정 저장소 라이브러리(`librecipelab.so`)와 JNI 바인딩 클래스
  `com.voxivoid.recipelab.NativeBackup`. Tether Cam과 Slot Finder가 씁니다. MIT 라이선스, © 2026 André Domingues,
  `camera-app/lib/RECIPE-LAB-LICENSE.txt` 참고.
- **Sony-PMCA-RE** (ma1co) — `install-camera-app.sh`가 카메라에 앱을 설치할 때 씁니다. 설치할 때 내려받으며 이 저장소에는
  들어 있지 않습니다. <https://github.com/ma1co/Sony-PMCA-RE>
- **Noto Sans KR** (Google / Adobe) — 일부 글자만 추려 `camera-app/assets/fonts/TetherKR-Regular.ttf`로 넣었습니다.
  SIL Open Font License 1.1, `camera-app/assets/fonts/OFL.txt` 참고.
- Flutter와 `phone-app/pubspec.yaml`에 적힌 Dart 패키지들은 각자의 라이선스를 따릅니다.

라이브 뷰 보조 기능(파형, 벡터스코프, 폴스 컬러, EL Zone)은 소니 Monitor & Control 앱의 아이디어를 따랐지만, 구현은
이 프로젝트가 직접 했습니다.

---

## 면책 조항

이 프로젝트는 **비공식** 취미 프로젝트입니다. **소니와 관계가 없으며, 소니가 보증하거나 지원하지 않습니다**. "Sony",
"α", "PlayMemories", "Imaging Edge" 및 관련 이름은 각 소유자의 상표이며, 호환성을 설명하기 위해서만 썼습니다.
카메라에 비공식 앱을 설치하는 것은 **본인 책임**입니다. 보증이 무효가 될 수 있으며, 제작자는 카메라, 폰, 메모리 카드,
사진의 손상에 대해 어떠한 책임도 지지 않습니다. 소중한 것은 꼭 백업해 두세요.
