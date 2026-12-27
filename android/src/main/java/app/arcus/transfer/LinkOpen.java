package app.arcus.transfer;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;

/**
 * Opens the QR code of Arcus Web (https://…/link#…) that the phone's camera has read. It shows nothing itself: the open
 * Arcus screen gets the link, so scanning does not put a second one on top of it.
 */
public final class LinkOpen extends Activity {
    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        Uri address=getIntent().getData();
        startActivity(new Intent(this,Home.class).putExtra("connectLink",address==null?"":address.toString())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP));
        finish();
    }
}
