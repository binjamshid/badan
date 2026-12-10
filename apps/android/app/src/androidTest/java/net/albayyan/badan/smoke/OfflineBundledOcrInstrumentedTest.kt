package net.albayyan.badan.smoke

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Process
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale
import java.util.concurrent.TimeUnit

/** Real bundled Latin OCR on in-memory synthetic text, in the target app's offline process.
 * No records, files, account, permission grants, network/OS changes, or Activity are involved. */
@RunWith(AndroidJUnit4::class)
class OfflineBundledOcrInstrumentedTest {
    @Test(timeout = 45_000)
    fun bundledLatinModelRecognizesSyntheticTextWithoutInternetPermission() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        assertEquals("net.binjamshid.badan", context.packageName)
        assertEquals("OCR must execute under the target app UID", context.applicationInfo.uid, Process.myUid())
        assertEquals(PackageManager.PERMISSION_DENIED,
            context.packageManager.checkPermission(Manifest.permission.INTERNET, context.packageName))
        assertEquals("The executing OCR process must not have network permission", PackageManager.PERMISSION_DENIED,
            context.checkPermission(Manifest.permission.INTERNET, Process.myPid(), Process.myUid()))

        val bitmap = Bitmap.createBitmap(1200, 300, Bitmap.Config.ARGB_8888)
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        try {
            val canvas = Canvas(bitmap)
            canvas.drawColor(Color.WHITE)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.BLACK
                textSize = 88f
                typeface = Typeface.create("sans-serif", Typeface.BOLD)
            }
            canvas.drawText("OFFLINE SAMPLE", 64f, 160f, paint)
            val result = Tasks.await(recognizer.process(InputImage.fromBitmap(bitmap, 0)), 30, TimeUnit.SECONDS)
            assertEquals("OFFLINE SAMPLE", result.text.trim().replace(Regex("\\s+"), " ").uppercase(Locale.ROOT))
        } finally {
            recognizer.close()
            bitmap.recycle()
        }
    }
}
