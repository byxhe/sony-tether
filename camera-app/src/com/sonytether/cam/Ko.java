package com.sonytether.cam;

/**
 * Every Korean string the camera screen shows. The firmware font has no Hangul, so assets/fonts/TetherKR-Regular.ttf
 * carries exactly these characters: run tools/subset-font.sh after changing anything here.
 */
final class Ko {
    private Ko() {}

    static final String WIFI_CONNECTING = "Wi-Fi 연결 중…";
    static final String WIFI_CONNECTED = "%s 연결됨";
    static final String WIFI_HELP_TITLE = "폰 핫스팟에 연결해주세요";
    static final String WIFI_HELP_BODY = "● 버튼을 누르면 Wi-Fi 설정이 열려요.\n폰 핫스팟을 한 번 등록하면 다음부터 자동으로 연결돼요.";
    static final String PHONE_CONNECTED = "폰 앱 연결됨";
    static final String PHONE_WAITING = "폰에서 Tether를 열어주세요";
    static final String SENT_COUNT = "보낸 사진 %d장";
    static final String KEYS = "▲ 격자  ◀▶ ISO  ▼ 기록  MENU 종료";
    static final String SCAN_RUNNING = "설정 읽는 중…";
    static final String SCAN_DONE = "설정 읽기 끝 (바뀐 곳 %d)";
    static final String SILENT_ON = "조용한 촬영 켬";
    static final String SILENT_OFF = "조용한 촬영 끔";
    static final String LOG_TITLE = "상세 기록    아무 버튼: 닫기";
    static final String READY = "준비됐어요";

    static final String SHOT = "%s 촬영됨";
    static final String SENT_PREVIEW = "%s 미리보기 보냄";
    static final String SENT_ORIGINAL = "%s 원본 보냄 (%.1f초)";
    static final String REMOTE_SHUTTER = "폰에서 셔터를 눌렀어요";
    static final String EXPOSURE_CHANGED = "폰에서 설정 변경: %s";
    static final String PHONE_JOINED = "폰이 연결됐어요";
    static final String PHONE_LEFT = "폰 연결이 끊겼어요";
    static final String TIMER_FIRED = "셀프타이머 촬영";
    static final String INTERVAL_STARTED = "인터벌 촬영 시작: %d초마다 %d장";
    static final String BRACKET_STARTED = "브라케팅 시작: %d장";
    static final String JOB_DONE = "연속 촬영 끝";
    static final String JOB_STOPPED = "연속 촬영 중지";
    static final String GRID_ON = "격자 켬";
    static final String GRID_OFF = "격자 끔";
}
