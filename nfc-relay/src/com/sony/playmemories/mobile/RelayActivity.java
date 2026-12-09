package com.sony.playmemories.mobile;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.widget.Toast;

/** Opened by the camera's NFC tag: start Tether and get out of the way. */
public class RelayActivity extends Activity {
    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        Intent i = new Intent();
        i.setClassName("com.sonytether.tether_phone", "com.sonytether.tether_phone.MainActivity");
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
        try { startActivity(i); }
        catch (Exception e) { Toast.makeText(this, "Tether 앱이 설치돼 있지 않아요", Toast.LENGTH_LONG).show(); }
        finish();
    }
}
