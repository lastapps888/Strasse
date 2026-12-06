package fr.strasse.strasse

import android.content.ComponentName
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.service.notification.NotificationListenerService
import android.view.KeyEvent
import android.os.SystemClock
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.ByteArrayOutputStream
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.security.MessageDigest
import android.os.Build
import android.app.PictureInPictureParams
import android.util.Rational
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * Activité principale. Deux canaux natifs :
 *  - `fr.strasse.strasse/music` : liste des titres de l'appareil (MediaStore).
 *  - `fr.strasse.strasse/system_media` : détection et commandes du lecteur système.
 *  - `fr.strasse.strasse/icons` : changement réel de l'icône de l'application (activity-alias).
 * AudioServiceActivity est requise par just_audio_background (lecture en arrière-plan).
 */
class MainActivity : AudioServiceActivity() {
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "fr.strasse.strasse/pip").setMethodCallHandler { call, result ->
            when (call.method) {
                "enterNavigationPiP" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(false)
                    } else {
                        try {
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational(16, 9))
                                .build()
                            result.success(enterPictureInPictureMode(params))
                        } catch (e: Exception) {
                            result.error("pip", e.message ?: "Picture-in-Picture indisponible.", null)
                        }
                    }
                }
                "isInPictureInPicture" -> {
                    result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "fr.strasse.strasse/system_media").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "permission" -> result.success(hasNotificationListenerAccess())
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
                            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                    "state" -> result.success(readSystemMediaState())
                    "playPause" -> result.success(controlSystemMedia("playPause"))
                    "play" -> result.success(controlSystemMedia("play"))
                    "pause" -> result.success(controlSystemMedia("pause"))
                    "next" -> result.success(controlSystemMedia("next"))
                    "previous" -> result.success(controlSystemMedia("previous"))
                    else -> result.notImplemented()
                }
            } catch (e: SecurityException) {
                result.error("permission", "Autorisez Strasse dans Accès aux notifications pour détecter les lecteurs audio.", null)
            } catch (e: Exception) {
                result.error("system_media", e.message ?: "Commande du lecteur système impossible.", null)
            }
        }

        MethodChannel(messenger, "fr.strasse.strasse/music").setMethodCallHandler { call, result ->
            when (call.method) {
                "listTracks" -> thread {
                    try {
                        val tracks = queryTracks()
                        main.post { result.success(tracks) }
                    } catch (e: SecurityException) {
                        main.post { result.error("permission", "Accès à la musique non autorisé.", null) }
                    } catch (e: Exception) {
                        main.post { result.error("query", e.message ?: "Lecture de la bibliothèque impossible.", null) }
                    }
                }
                "metadataForFile" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("invalid", "Chemin du fichier manquant.", null)
                    } else thread {
                        var retriever: MediaMetadataRetriever? = null
                        try {
                            retriever = MediaMetadataRetriever()
                            retriever.setDataSource(path)
                            val artworkBytes = retriever.embeddedPicture
                            val artwork = if (artworkBytes == null) null else {
                                val decoded = BitmapFactory.decodeByteArray(artworkBytes, 0, artworkBytes.size)
                                if (decoded == null) null else {
                                    val longest = maxOf(decoded.width, decoded.height)
                                    val scaled = if (longest > 512) {
                                        val ratio = 512.0 / longest.toDouble()
                                        Bitmap.createScaledBitmap(
                                            decoded,
                                            maxOf(1, (decoded.width * ratio).toInt()),
                                            maxOf(1, (decoded.height * ratio).toInt()),
                                            true,
                                        )
                                    } else decoded
                                    val output = ByteArrayOutputStream()
                                    scaled.compress(Bitmap.CompressFormat.JPEG, 84, output)
                                    if (scaled !== decoded) scaled.recycle()
                                    if (!decoded.isRecycled) decoded.recycle()
                                    output.toByteArray()
                                }
                            }
                            val metadata = mapOf(
                                "title" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE),
                                "artist" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST),
                                "album" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                                "durationMs" to (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L),
                                "artwork" to artwork,
                            )
                            main.post { result.success(metadata) }
                        } catch (e: Exception) {
                            main.post { result.success(emptyMap<String, Any>()) }
                        } finally {
                            try { retriever?.release() } catch (_: Exception) {}
                        }
                    }
                }
                "listPlaylists" -> result.success(emptyList<Any>())
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "fr.strasse.strasse/icons").setMethodCallHandler { call, result ->
            when (call.method) {
                "supported" -> result.success(true)
                "current" -> result.success(currentIcon(call.argument<List<String>>("names") ?: emptyList()))
                "set" -> {
                    val names = call.argument<List<String>>("names") ?: emptyList()
                    val target = call.argument<String>("name")
                    if (target == null || !names.contains(target)) {
                        result.error("invalid", "Icône inconnue.", null)
                    } else {
                        try {
                            setIcon(names, target)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("icon", e.message ?: "Changement d'icône impossible.", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "fr.strasse.strasse/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                "openInstallSettings" -> {
                    try {
                        val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("settings", e.message ?: "Réglage indisponible.", null)
                    }
                }
                // Vrai seulement si l'APK téléchargé est signé par la même clé que l'application installée.
                "sameSigner" -> {
                    val path = call.argument<String>("path")
                    if (path == null) result.error("invalid", "Chemin manquant.", null)
                    else thread {
                        val ok = try { sameSigner(path) } catch (e: Exception) { false }
                        main.post { result.success(ok) }
                    }
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("invalid", "Chemin manquant.", null)
                    } else {
                        try {
                            val file = File(path)
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                            val i = Intent(Intent.ACTION_VIEW)
                            i.setDataAndType(uri, "application/vnd.android.package-archive")
                            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("install", e.message ?: "Installation impossible.", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }


    private fun hasNotificationListenerAccess(): Boolean {
        val enabled = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: return false
        val expected = ComponentName(this, StrasseMediaNotificationListener::class.java)
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == expected }
    }

    private fun activeMediaController(): MediaController? {
        if (!hasNotificationListenerAccess()) return null
        return try {
            val manager = getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
            val sessions = manager.getActiveSessions(ComponentName(this, StrasseMediaNotificationListener::class.java))
            sessions.firstOrNull { it.playbackState?.state == android.media.session.PlaybackState.STATE_PLAYING }
                ?: sessions.firstOrNull { it.metadata != null || it.playbackState != null }
        } catch (_: SecurityException) {
            null
        }
    }

    private fun readSystemMediaState(): Map<String, Any?> {
        val permitted = hasNotificationListenerAccess()
        val controller = activeMediaController()
        val metadata = controller?.metadata
        val playback = controller?.playbackState
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return mapOf(
            "permission" to permitted,
            "musicActive" to audio.isMusicActive,
            "playing" to (playback?.state == android.media.session.PlaybackState.STATE_PLAYING),
            "title" to metadata?.getString(android.media.MediaMetadata.METADATA_KEY_TITLE),
            "artist" to metadata?.getString(android.media.MediaMetadata.METADATA_KEY_ARTIST),
            "album" to metadata?.getString(android.media.MediaMetadata.METADATA_KEY_ALBUM),
            "durationMs" to (metadata?.getLong(android.media.MediaMetadata.METADATA_KEY_DURATION) ?: 0L),
            "positionMs" to (playback?.position ?: 0L),
            "packageName" to controller?.packageName,
            "artworkUri" to metadata?.getString(android.media.MediaMetadata.METADATA_KEY_ART_URI),
        )
    }

    private fun dispatchSystemMediaKey(keyCode: Int) {
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val now = SystemClock.uptimeMillis()
        audio.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0))
        audio.dispatchMediaKeyEvent(KeyEvent(SystemClock.uptimeMillis(), now, KeyEvent.ACTION_UP, keyCode, 0))
    }

    private fun controlSystemMedia(action: String): Boolean {
        val controller = activeMediaController()
        if (controller != null) {
            when (action) {
                "playPause" -> {
                    if (controller.playbackState?.state == android.media.session.PlaybackState.STATE_PLAYING) {
                        controller.transportControls.pause()
                    } else {
                        controller.transportControls.play()
                    }
                }
                "play" -> controller.transportControls.play()
                "pause" -> controller.transportControls.pause()
                "next" -> controller.transportControls.skipToNext()
                "previous" -> controller.transportControls.skipToPrevious()
                else -> return false
            }
            return true
        }
        val keyCode = when (action) {
            "playPause" -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            "play" -> KeyEvent.KEYCODE_MEDIA_PLAY
            "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "previous" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            else -> return false
        }
        dispatchSystemMediaKey(keyCode)
        return true
    }

    private fun sameSigner(apkPath: String): Boolean {
        fun digests(info: PackageInfo?): Set<String> {
            if (info == null) return emptySet()
            val sigs: Array<Signature>? = if (Build.VERSION.SDK_INT >= 28) {
                val si = info.signingInfo
                if (si == null) null else if (si.hasMultipleSigners()) si.apkContentsSigners else si.signingCertificateHistory
            } else {
                @Suppress("DEPRECATION") info.signatures
            }
            val md = MessageDigest.getInstance("SHA-256")
            return sigs?.map { md.digest(it.toByteArray()).joinToString("") { b -> "%02x".format(b) } }?.toSet() ?: emptySet()
        }
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
        val mine = digests(packageManager.getPackageInfo(packageName, flags))
        val theirs = digests(packageManager.getPackageArchiveInfo(apkPath, flags))
        return mine.isNotEmpty() && theirs.isNotEmpty() && mine.intersect(theirs).isNotEmpty()
    }

    private fun queryTracks(): List<Map<String, Any?>> {
        val uri = if (Build.VERSION.SDK_INT >= 29) MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL) else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(
            MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE, MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM, MediaStore.Audio.Media.DURATION,
        )
        val out = ArrayList<Map<String, Any?>>()
        contentResolver.query(uri, projection, "${MediaStore.Audio.Media.IS_MUSIC} != 0", null, "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC")?.use { c ->
            val iId = c.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val iTitle = c.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val iArtist = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val iAlbum = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val iDur = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            while (c.moveToNext()) {
                val id = c.getLong(iId)
                val artist = c.getString(iArtist)
                out.add(
                    mapOf(
                        "id" to id.toString(),
                        "title" to (c.getString(iTitle) ?: ""),
                        // MediaStore renvoie « <unknown> » quand l'artiste est absent des métadonnées.
                        "artist" to (if (artist == null || artist == "<unknown>") "" else artist),
                        "album" to (c.getString(iAlbum) ?: ""),
                        "durationMs" to c.getLong(iDur),
                        "uri" to ContentUris.withAppendedId(uri, id).toString(),
                    ),
                )
            }
        }
        return out
    }

    // ---- Icônes alternatives : un activity-alias par icône, un seul activé à la fois.
    private fun alias(name: String) = ComponentName(packageName, "$packageName.icon.$name")

    private fun isEnabled(name: String): Boolean {
        val cn = alias(name)
        return when (packageManager.getComponentEnabledSetting(cn)) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
            PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> try {
                packageManager.getActivityInfo(cn, PackageManager.MATCH_DISABLED_COMPONENTS).enabled
            } catch (e: Exception) {
                false
            }
            else -> false
        }
    }

    private fun currentIcon(names: List<String>): String? = names.firstOrNull { isEnabled(it) }

    private fun setIcon(names: List<String>, target: String) {
        // On active la nouvelle icône avant de désactiver les autres : l'application reste toujours lançable.
        packageManager.setComponentEnabledSetting(alias(target), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        for (n in names) {
            if (n != target) {
                packageManager.setComponentEnabledSetting(alias(n), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
        }
    }
}


/** Permission d'accès aux sessions actives accordée par l'utilisateur dans les réglages Android. */
class StrasseMediaNotificationListener : NotificationListenerService()
