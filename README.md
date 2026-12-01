# FLICK (병뚜껑 튕기기 MVP)

병뚜껑을 손가락으로 튕겨 멀리 보내고, 간 거리만큼 보증금(₩)을 받아 강화하는 도트 증분 게임입니다. Godot 4.3, 320×180 픽셀 해상도로 만들었습니다.

## 실행
1. [Godot 4.3](https://godotengine.org/download)을 설치합니다.
2. Godot에서 이 폴더의 `project.godot`을 열고 F5로 실행합니다.

## 조작
- **조준**: 화면을 누른 채 뒤로 드래그하고, 놓으면 발사됩니다. 새총 방식이라 당긴 길이가 힘이 됩니다.
- **비행 중 클릭**: 탄산 분사로 가속합니다. 강화로 해금되고, 사용 횟수에 제한이 있습니다.

## 구간 (거리에 따라 배경이 바뀜)
| 거리 | 구간 | 마찰 | 보증금 배율 |
|---|---|---|---|
| 0m | 책상 | 높음 | x1 |
| 30m | 교실 복도 | 낮음 | x2 |
| 100m | 골목길 | 중간 | x3 |
| 250m | 편의점 앞 | 중간 | x5 |
| 500m | 고속도로 | 매우 낮음 | x10 |

## 파일
- `logic.gd`: 물리, 착지 판정, 비용, 정산 같은 규칙. 노드를 쓰지 않아서 테스트할 수 있습니다.
- `main.gd`: 입력, 화면 그리기, UI, 저장(`user://save.json`)
- `tests/test_logic.gd`: 규칙 테스트. `godot --headless --script res://tests/test_logic.gd`로 실행합니다.
- `fonts/Galmuri9.ttf`: 한글 도트 폰트 [Galmuri](https://github.com/quiple/galmuri) (SIL OFL 1.1, `fonts/Galmuri-OFL.md`)
