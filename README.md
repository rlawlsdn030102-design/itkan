# 잇칸 (EATKAN) — 대화형 AI 주방 에이전트

냉장고·냉동실·팬트리의 식재료를 관리하고, 멀티모달 AI로 **사진 스캔 입고 → 대화형 복합 명령 실행 → 임박 재료 구출 및 맞춤 레시피 추천 → 음성 조리 코치 → 장보기·쇼핑몰 연결**까지 주방의 전체 흐름을 하나로 잇는 Flutter 기반 Android 앱입니다.

> 2026학년도 2학기 모바일프로그래밍 팀프로젝트 최종 제출 소스 (8팀: 김진우, 김민규, 김준서)

## 핵심 AI·API 활용 구조

| 기능 | 활용 API / 기술 | 입력 → AI 작업 → 앱 검증·반영 |
|---|---|---|
| **식재료·냉장고 사진 AI 스캔** | OpenAI Responses API (**Vision** 멀티모달) | 식재료/냉장고/식품 라벨 사진 → 품목·수량·분류·보관위치·인쇄된 소비기한 구조화 → 후보 확인 화면에서 사용자 검증 후 일괄 입고 |
| **복합 주방 에이전트 플랜** | OpenAI Responses API (**JSON Output** + 대화 맥락) | 한 문장 복합 요청(예: *"두부 100g 썼고 15분 요리 추천해서 없는 재료 장보기에 담아줘"*) → 단계별 실행 계획 생성 → 사용자 체크·승인 후 순차 실행 및 되돌리기(Undo) |
| **대화형 주방 어시스턴트** | OpenAI Responses API + STT (`speech_to_text`) + TTS (`flutter_tts`) | 텍스트/음성 자연어 명령·후속 질문 → 21종 구조화 의도 해석(복합 계획은 그중 11종만 허용) → 실행 전 승인 카드·버전 충돌 검사·Undo |
| **임박 재료 구출 & 맞춤 레시피 추천·수정** | OpenAI Responses API (`json_object`) | D-3 임박 재료 / 다중 선택 묶음·인분·시간·도구·알레르기 → 보관 연장 팁 & 레시피 생성/수정 → 앱 후검증(인분·시간·선택 재료·제외 성분) 후 저장·조리 차감 |
| **영수증 OCR + AI 구조화 입고** | Google ML Kit 한국어 OCR + OpenAI Responses API | 영수증 촬영/선택 → 온디바이스 개인정보 마스킹·원문 편집 → AI 품목 구조화 & 원문 근거(`evidence`) 대조 → 확인 후 입고 |
| **소비 기록 기반 AI 조언 & 쇼핑 연결** | OpenAI Responses API + Android 알림 + 쇼핑몰 딥링크 | 최근 30일 사용·폐기 집계 근거 ID 기반 행동 조언 / 부족 재료 합산 및 쿠팡·네이버쇼핑·컬리 연결 |

## 디자인 시스템 & UI/UX (`Editorial Botanical Atelier`)

- **타이포그래피·테마 (`lib/design/app_theme.dart`)**: `Pretendard` 5종 웨이트(Regular~ExtraBold, SIL OFL) 오프라인 번들, 웜 크림(`#F8F6F0`)·보태니컬 세이지(`#20513C`)·딥 에메랄드(`#133326`)·테라코타(`#B1411F`) 팔레트(WCAG AA 명도 대비 및 대형 글꼴 2.0x 검증).
- **스튜디오 3D 주방 경험**: 11종 스튜디오 식재료 투명 PNG 컷아웃(`assets/images/ingredients/`), LED 매입 조명과 반투명 유리·오크 선반(`storage_interior.dart`), BESPOKE 매트 에메랄드 냉장고·플루티드 오크 팬트리 도어(`fridge_scene.dart`).
- **전용 모션·컴포넌트 (`lib/design/kitchen_motion.dart`)**: 햅틱·스케일 터치 피드백(`TactilePress`), 딥 에메랄드 CTA(`EmeraldGradientButton`), 다크 실크 AI 히어로 카드(`AtelierHeroCard`), 고정폭 숫자 신선도 배지(`FreshnessPill`).

## 실행 방법

개발 환경은 **Flutter 3.47.2, Dart 3.13.2, Android SDK 36, Node.js 24**입니다. Android 7.0(API 24) 이상 기기 또는 에뮬레이터를 연결한 뒤 저장소 루트에서 실행합니다.

### 1. 기본 실행 (API 키 없이 로컬/체험 모드 확인)

```sh
flutter pub get --enforce-lockfile
flutter devices
flutter run
```

여러 기기가 연결되어 있으면 `flutter run -d <기기 ID>`로 선택합니다. 첫 화면에서 샘플 주방을 열거나 **내 재료 등록부터 시작**을 눌러 직접 입력할 수 있습니다.

### 2. 실시간 OpenAI API 연결 실행 (권장 시연 방식)

제공자 API 키가 모바일 APK에 포함되지 않도록, 개발 PC의 로컬 Node 중계(`tool/local_ai_proxy.mjs`)가 OpenAI Responses API(텍스트·Vision 멀티모달·JSON 출력)를 중계합니다.

1. `config/ai.example.json`을 `config/ai.local.json`으로 복사하고 값을 채웁니다.
   ```json
   {
     "AI_BASE_URL": "https://api.openai.com/v1/responses",
     "AI_API_FORMAT": "response",
     "AI_MODEL": "gpt-4.1-mini",
     "AI_API_KEY": "<본인 또는 테스트용 OpenAI API Key>"
   }
   ```
   *(주의: `AI_API_FORMAT`은 반드시 `"response"`로 설정해야 하며, `config/ai.local.json`은 `.gitignore`로 자동 제외됩니다.)*
2. Android 기기 또는 에뮬레이터를 연결한 뒤 실행 스크립트를 실행합니다.
   - **macOS / Linux**: `sh tools/run_ai_local.sh`
   - **Windows PowerShell**: `.\tools\run_ai_local.ps1`
3. 앱의 **AI 요리** 탭 상단 배지에서 **실시간 AI 연결됨 · 모델명 (Vision)** 상태를 확인할 수 있습니다.

## 주요 시연 흐름

1. **재료 채우기 → 식재료·냉장고 사진 AI 스캔** (또는 영수증 OCR): 사진 속 식재료를 Vision AI가 인식해 후보 화면에서 확인 후 냉장고 선반에 일괄 입고합니다.
2. **AI 요리 → 오늘의 임박 재료 구출**: D-3 이내 임박 재료를 원탭으로 묶어 보관 연장 팁과 임박 재료를 1종 이상 반드시 쓰는 레시피를 추천받습니다(시연 전 시간 조건을 15분으로 선택).
3. **주방 대화(마이크/채팅) → 복합 명령 에이전트 플랜**: *"두부 100g 썼고 남은 재료로 15분 요리 추천해서 없는 재료 장보기에 담아줘"* 입력 시 단계별 실행 계획 카드가 제시되며, 승인 시 재고 차감 → 레시피 추천 → 부족 재료 장보기 담기가 순서대로 실행됩니다.
4. **조리 모드 & 장보기 연결**: 단계별 AI 음성 요리 코치로 조리를 진행하고 실제 사용량을 소비기한 우선 묶음으로 차감하며, 장보기에서 쿠팡·네이버쇼핑·컬리로 이동해 구매·부분 입고를 완료합니다.

## 프로젝트 구조와 자동 검증

- `lib/models/`: 재고(`inventory.dart`), 레시피(`recipe.dart`), 장보기(`shopping.dart`), 대화·실행 계획(`assistant_command.dart`)
- `lib/services/`: AI 통신·Vision·구출(`ai_service.dart`), 대화·멀티스텝 계획(`assistant_service.dart`), OCR·Vision 입고(`intake_ai_service.dart`), 소비 조언(`insight_ai_service.dart`), SQLite 저장소(`inventory_store.dart`), 장보기(`shopping_store.dart`), 알림(`reminder_service.dart`)
- `lib/screens/` · `lib/widgets/` · `lib/design/` · `assets/`: 냉장고 문 열림·선반 UI, 입고/후보 확인, AI 요리/조리 코치, 대화형 에이전트, 장보기 화면, 모션·히어로 키트(`kitchen_motion.dart`), `Pretendard` 서체(`assets/fonts/`) 및 11종 스튜디오 식재료 PNG(`assets/images/ingredients/`)
- `tool/` · `tools/`: 로컬 AI 중계(`local_ai_proxy.mjs`), 중계 테스트, macOS/Windows 실행 스크립트

```sh
flutter analyze
flutter test
node --test tool/local_ai_proxy.test.mjs
```

릴리스 APK 빌드와 서명 방법은 [Android 릴리스 안내](android/RELEASE.md)를 참고하세요.
