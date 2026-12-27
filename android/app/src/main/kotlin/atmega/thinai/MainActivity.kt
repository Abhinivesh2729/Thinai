package atmega.thinai

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.provider.CalendarContract
import android.provider.ContactsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thinai/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // The public tunnel runs the bundled cloudflared from here.
                    "nativeLibraryDir" -> result.success(applicationInfo.nativeLibraryDir)
                    // Thiran skills hand their results to the phone's own apps.
                    // Both open a pre-filled editor the user saves themselves,
                    // so Thinai needs no calendar or contacts permission.
                    "insertCalendarEvent" -> {
                        val intent = Intent(Intent.ACTION_INSERT)
                            .setData(CalendarContract.Events.CONTENT_URI)
                            .putExtra(CalendarContract.Events.TITLE, call.argument<String>("title"))
                            .putExtra(
                                CalendarContract.EXTRA_EVENT_BEGIN_TIME,
                                call.argument<Number>("begin")?.toLong() ?: 0L,
                            )
                            .putExtra(
                                CalendarContract.EXTRA_EVENT_END_TIME,
                                call.argument<Number>("end")?.toLong() ?: 0L,
                            )
                            .putExtra(CalendarContract.Events.HAS_ALARM, 1)
                        result.success(launch(intent))
                    }
                    "insertContact" -> {
                        val intent = Intent(ContactsContract.Intents.Insert.ACTION)
                            .setType(ContactsContract.RawContacts.CONTENT_TYPE)
                            .putExtra(ContactsContract.Intents.Insert.NAME, call.argument<String>("name"))
                            .putExtra(ContactsContract.Intents.Insert.COMPANY, call.argument<String>("company"))
                            .putExtra(ContactsContract.Intents.Insert.JOB_TITLE, call.argument<String>("title"))
                        val phones = call.argument<List<String>>("phones") ?: emptyList()
                        val emails = call.argument<List<String>>("emails") ?: emptyList()
                        val rows = ArrayList<ContentValues>()
                        for (p in phones) {
                            rows.add(ContentValues().apply {
                                put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.Phone.CONTENT_ITEM_TYPE)
                                put(ContactsContract.CommonDataKinds.Phone.NUMBER, p)
                                put(ContactsContract.CommonDataKinds.Phone.TYPE, ContactsContract.CommonDataKinds.Phone.TYPE_MOBILE)
                            })
                        }
                        for (e in emails) {
                            rows.add(ContentValues().apply {
                                put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.Email.CONTENT_ITEM_TYPE)
                                put(ContactsContract.CommonDataKinds.Email.ADDRESS, e)
                            })
                        }
                        val city = call.argument<String>("city")
                        if (!city.isNullOrEmpty()) {
                            rows.add(ContentValues().apply {
                                put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.StructuredPostal.CONTENT_ITEM_TYPE)
                                put(ContactsContract.CommonDataKinds.StructuredPostal.CITY, city)
                            })
                        }
                        val site = call.argument<String>("website")
                        if (!site.isNullOrEmpty()) {
                            rows.add(ContentValues().apply {
                                put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.Website.CONTENT_ITEM_TYPE)
                                put(ContactsContract.CommonDataKinds.Website.URL, site)
                            })
                        }
                        intent.putParcelableArrayListExtra(ContactsContract.Intents.Insert.DATA, rows)
                        result.success(launch(intent))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun launch(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
    }
}
