package vn.footleague.footleague_client

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // FR-31: channel named in AndroidManifest (default_notification_channel_id); high importance shows a heads-up banner.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("footleague_updates", "Tin giải đấu", NotificationManager.IMPORTANCE_HIGH))
        }
    }
}
