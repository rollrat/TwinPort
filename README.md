# TwinPort

A macOS menu bar utility for switching an LG 32GP850 monitor and a Bluetooth Logitech MX Master 3S for Mac between two Macs. The menu is in Korean.

## 사용 방법

두 Mac에 각각 설치한 뒤 **현재 마우스가 연결된 Mac**에서 메뉴 막대 아이콘이나 단축키로 목적지를 선택하세요. 키보드는 직접 전환합니다.

| 목적지 | 단축키 | 화면 | 마우스 | 키보드 안내 |
| --- | --- | --- | --- | --- |
| Mac A | ⌃⇧⌘1 | HDMI 1 | 3번 | 2번 |
| Mac B | ⌃⇧⌘2 | HDMI 2 | 2번 | 3번 |

- **마우스 함께 전환**을 끄면 단축키로 화면만 바꿀 수 있습니다.
- **개별 전환**에서는 화면과 마우스를 따로 제어합니다.
- **로그인 시 실행**은 각 Mac에서 선택합니다.
- 입력이 돌아오지 않으면 모니터 조이스틱과 마우스 바닥의 Easy-Switch 버튼을 사용하세요.

## 빌드와 설치

Apple Silicon Mac과 macOS 13 이상을 대상으로 합니다. Xcode Command Line Tools가 필요합니다.

```sh
git clone https://github.com/rollrat/TwinPort.git
cd TwinPort
make
open build
```

빌드된 TwinPort.app을 응용 프로그램 폴더에 복사한 뒤 실행하세요. 로컬에서 임시 서명한 앱이므로 재빌드 후 권한을 다시 허용해야 할 수 있습니다. 같은 단축키를 쓰는 이전 버전은 먼저 종료하세요.

마우스를 쓰려면 시스템 설정 → 개인정보 보호 및 보안 → 입력 모니터링에서 TwinPort를 허용하고 앱을 다시 실행하세요. **마우스 채널 확인**으로 현재 연결을 확인할 수 있습니다. 화면 전환에는 이 권한이 필요하지 않습니다.

## 지원 범위와 검증 상태

- LG 32GP850의 HDMI EDID 모델 코드 GSM776E를 사용합니다. 같은 모델이 여러 대 감지되면 화면 전환을 중단합니다.
- MX Master 3S for Mac의 Bluetooth 장치 ID는 046D:B034입니다. 한 대만 연결한 구성을 가정합니다. Bolt 수신기는 지원하지 않습니다.
- 두 Mac이 각각 모니터에 DDC 명령을 보낼 수 있어야 합니다. 도크나 어댑터, macOS 업데이트에 따라 비공개 IOAVService API가 동작하지 않을 수 있습니다.
- `make check`는 마우스 감지 결과와 입력 모니터링 권한을 출력하고 화면 전환 패킷만 계산합니다. 장치 전환 명령은 보내지 않습니다.
- 빌드 및 장치 감지를 확인했습니다. 실제 마우스 전환과 두 Mac 사이의 왕복 전환은 아직 실험 단계입니다. 명령 전송 성공만으로 장치 전환 완료를 확인할 수는 없습니다.

## 개인정보와 구현

앱은 네트워크를 사용하지 않으며 키 입력 내용을 저장하지 않습니다. 모니터 식별에는 EDID의 제조사와 제품 코드만 비교합니다. 소스의 `channel()` 함수와 메뉴 문구에서 채널 배치를 변경할 수 있습니다.

프로토콜 참고 자료는 [ddcutil의 LG 입력 전환 문서](https://github.com/rockowitz/ddcutil/wiki/Switching-input-source-on-LG-monitors)와 [HID++ 2.0 Change Host](https://github.com/PixlOne/logiops/wiki/HIDPP--2.0)입니다.

[MIT License](LICENSE)
