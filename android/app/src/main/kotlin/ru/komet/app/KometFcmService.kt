package ru.komet.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.graphics.Bitmap
import android.graphics.Typeface
import android.os.Build
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.StrikethroughSpan
import android.text.style.StyleSpan
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.LocusIdCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.json.JSONArray
import org.json.JSONObject

class KometFcmService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        Log.d("KometFcm", "onMessageReceived type=${data["type"]} keys=${data.keys}")
        if (data.isEmpty()) return
        val type = data["type"]
        FkmState.restore(applicationContext)
        if (FkmState.enabled && type != "InboundCall" && type != "CallFinished") {
            Log.d("KometFcm", "message push dropped: FKM handles messages")
            return
        }
        KometNotifier(applicationContext).handle(data)
        if (type != "InboundCall" && type != "CallFinished") {
            LauncherBadge.countPush(applicationContext, data["mc"]?.toLongOrNull() ?: 0L)
        }
    }
}

class KometNotifier(private val ctx: Context) {

    companion object {
        private const val CHANNEL_ID = "komet_messages"
        private const val CHANNEL_NAME = "Сообщения"
        private const val GROUP_KEY = "komet_messages_group"
        private const val SUMMARY_ID = 424200
        private const val PREFS = "komet_push"
        private const val FLN_RECEIVER =
            "com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver"
        private const val FLN_ACTION_TAPPED =
            "com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver.ACTION_TAPPED"
        private const val FLN_INPUT_RESULT = "FlutterLocalNotificationsPluginInputResult"
        private const val HISTORY_LIMIT = 8
        private const val ACCENT = 0xFF7C6BF0.toInt()
    }

    private data class Hist(
        val text: String,
        val key: String,
        val name: String,
        val ts: Long,
        val mid: String,
        val deleted: Boolean,
    )

    // Что нужно для перерисовки чата, когда нового пуша нет: правка и удаление
    // приходят без заголовка, аккаунта и признака группы.
    private data class ChatMeta(val title: String, val account: Int, val group: Boolean)

    fun handle(data: Map<String, String>) {
        val type = data["type"]
        if (type == "CallFinished") {
            CallNotifier.finishCall(ctx, data)
            return
        }
        if (!ChatNotifications.enabled(ctx)) {
            Log.d("KometFcm", "push dropped: notifications disabled in settings")
            return
        }
        if (type == "InboundCall") CallNotifier.showIncoming(ctx, data) else showMessage(data)
    }

    private fun manager(): NotificationManager =
        ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (manager().getNotificationChannel(CHANNEL_ID) == null) {
            manager().createNotificationChannel(
                NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_HIGH),
            )
        }
    }

    private fun notifIdOf(chatId: Long): Int = (chatId and 0x7fffffff).toInt()

    private fun showMessage(data: Map<String, String>) {
        val chatId = data["mc"]?.toLongOrNull() ?: return
        val notifId = notifIdOf(chatId)
        if (ChatNotifications.isDisplayed(chatId)) {
            manager().cancel(notifId)
            clearChat(chatId)
            syncSummary(notifId, null)
            return
        }
        val senderId = data["suid"] ?: ""
        val senderName = data["userName"] ?: data["title"] ?: "MAX"
        val chatTitle = data["title"] ?: senderName
        val text = data["msg"] ?: data["body"] ?: data["text"] ?: "Новое сообщение"
        val ts = data["ctime"]?.toLongOrNull() ?: data["ttime"]?.toLongOrNull()
            ?: System.currentTimeMillis()

        ensureChannel()

        val active = activeIds()
        if (!active.contains(notifId)) clearChat(chatId)
        val meta = ChatMeta(chatTitle, data["c"]?.toIntOrNull() ?: 0, chatTitle != senderName)
        saveMeta(chatId, meta)
        val history = appendHistory(
            chatId,
            Hist(text, senderId, senderName, ts, data["msgid"] ?: "", false),
        )

        render(chatId, notifId, meta, history, alertOnce = false)
        updateSummary(notifId, senderName, text, ts, active)
    }

    fun cancelChat(chatId: Long) {
        val notifId = notifIdOf(chatId)
        manager().cancel(notifId)
        clearChat(chatId)
        syncSummary(notifId, null)
    }

    fun markRead(chatId: Long) {
        LauncherBadge.dropChat(ctx, chatId, loadHistory(chatId).size)
        cancelChat(chatId)
    }

    fun notifiedChats(): List<Long> {
        val active = activeIds()
        return pushPrefs().all.keys
            .filter { it.startsWith("meta_") }
            .mapNotNull { it.removePrefix("meta_").toLongOrNull() }
            .filter { active.contains(notifIdOf(it)) }
    }

    // Сообщение отредактировали — правим текст в уже висящем уведомлении.
    fun editMessage(data: Map<String, String>) {
        val chatId = data["mc"]?.toLongOrNull() ?: return
        val mid = data["msgid"]?.takeIf { it.isNotEmpty() } ?: return
        val text = data["msg"]?.takeIf { it.isNotEmpty() } ?: return

        val history = loadHistory(chatId)
        val index = history.indexOfLast { it.mid == mid }
        if (index < 0) return
        val old = history[index]
        if (old.deleted || old.text == text) return

        val updated = history.toMutableList()
        updated[index] = old.copy(text = text)
        saveHistory(chatId, updated)

        val notifId = notifIdOf(chatId)
        if (!activeIds().contains(notifId)) return
        val meta = loadMeta(chatId) ?: return
        render(chatId, notifId, meta, updated, alertOnce = true)
        syncSummary(notifId, updated.last())
    }

    // Сообщение удалили. keep — включено «показывать удалённые сообщения»:
    // тогда строка остаётся в шторке, но зачёркнутой и с пометкой.
    fun removeMessage(data: Map<String, String>) {
        val chatId = data["mc"]?.toLongOrNull() ?: return
        val mid = data["msgid"]?.takeIf { it.isNotEmpty() } ?: return
        val keep = data["keep"] == "true"

        val history = loadHistory(chatId)
        val index = history.indexOfLast { it.mid == mid }
        if (index < 0) return
        if (keep && history[index].deleted) return

        val updated = history.toMutableList()
        if (keep) {
            updated[index] = updated[index].copy(deleted = true)
        } else {
            updated.removeAt(index)
        }

        val notifId = notifIdOf(chatId)
        if (updated.isEmpty()) {
            clearChat(chatId)
            manager().cancel(notifId)
            syncSummary(notifId, null)
            return
        }

        saveHistory(chatId, updated)
        if (!activeIds().contains(notifId)) return
        val meta = loadMeta(chatId) ?: return
        render(chatId, notifId, meta, updated, alertOnce = true)
        syncSummary(notifId, updated.last())
    }

    private fun render(
        chatId: Long,
        notifId: Int,
        meta: ChatMeta,
        history: List<Hist>,
        alertOnce: Boolean,
    ) {
        if (history.isEmpty()) return
        ensureChannel()

        val newest = history.last()
        val avatarCache = HashMap<String, Bitmap>()
        val personCache = HashMap<String, Person>()
        fun avatarFor(key: String, name: String): Bitmap =
            avatarCache.getOrPut(key) { NotifAvatars.load(ctx, key, name) }
        fun personFor(key: String, name: String): Person =
            personCache.getOrPut(key) {
                Person.Builder()
                    .setName(name)
                    .setKey(key)
                    .setIcon(IconCompat.createWithBitmap(avatarFor(key, name)))
                    .build()
            }

        val shortcutId = "chat_$chatId"
        publishShortcut(shortcutId, chatId, meta.title, personFor(newest.key, newest.name))

        val style = NotificationCompat.MessagingStyle(Person.Builder().setName("Вы").build())
        if (meta.group) {
            style.conversationTitle = meta.title
            style.isGroupConversation = true
        }
        for (h in history) {
            style.addMessage(displayText(h), h.ts, personFor(h.key, h.name))
        }

        val channelId = ChatTones.messageChannel(
            ctx,
            CHANNEL_ID,
            meta.account.toLong(),
            chatId,
            meta.title,
            shortcutId,
        )
        val builder = NotificationCompat.Builder(ctx, channelId)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ACCENT)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setGroup(GROUP_KEY)
            .setWhen(newest.ts)
            .setShowWhen(true)
            .setOnlyAlertOnce(alertOnce)
            .setContentIntent(openIntent(notifId, chatId))
            .setShortcutId(shortcutId)
            .setLocusId(LocusIdCompat(shortcutId))
            .setStyle(style)
            .setLargeIcon(avatarFor(newest.key, newest.name))

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            ChatTones.messageTone(ctx, meta.account.toLong(), chatId)?.let { builder.setSound(it) }
        }

        if (meta.account != 0) {
            val latest = history.lastOrNull { !it.deleted }
            val replyTo = latest?.mid?.toLongOrNull()
            builder.addAction(replyAction(notifId, meta.account, chatId, replyTo))
            if (latest != null && replyTo != null) {
                builder.addAction(readAction(notifId, meta.account, chatId, replyTo, latest.ts))
            }
        }

        manager().notify(notifId, builder.build())
    }

    private fun displayText(h: Hist): CharSequence {
        if (!h.deleted) return h.text
        val sb = SpannableStringBuilder(ctx.getString(R.string.notif_deleted_prefix))
        sb.append(' ')
        val start = sb.length
        sb.append(h.text)
        sb.setSpan(StrikethroughSpan(), start, sb.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        return sb
    }

    private fun plainText(h: Hist): String =
        if (h.deleted) "${ctx.getString(R.string.notif_deleted_prefix)} ${h.text}" else h.text

    private fun updateSummary(
        notifId: Int,
        senderName: String,
        text: String,
        ts: Long,
        activeBefore: Set<Int>,
    ) {
        val reg = loadRegistry()
        val kept = JSONObject()
        val keys = reg.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val id = k.toIntOrNull() ?: continue
            if (id == notifId) continue
            val entry = reg.optJSONObject(k) ?: continue
            if (activeBefore.contains(id)) kept.put(k, entry)
        }
        kept.put(
            notifId.toString(),
            JSONObject().put("n", senderName).put("t", text).put("ts", ts),
        )
        saveRegistry(kept)
        publishSummary(entriesOf(kept))
    }

    // `newest` == null — уведомление чата ушло из шторки.
    private fun syncSummary(notifId: Int, newest: Hist?) {
        val active = activeIds()
        val reg = loadRegistry()
        val kept = JSONObject()
        val keys = reg.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val id = k.toIntOrNull() ?: continue
            if (id == notifId) continue
            val entry = reg.optJSONObject(k) ?: continue
            if (active.contains(id)) kept.put(k, entry)
        }
        if (newest != null && active.contains(notifId)) {
            kept.put(
                notifId.toString(),
                JSONObject()
                    .put("n", newest.name)
                    .put("t", plainText(newest))
                    .put("ts", newest.ts),
            )
        }
        saveRegistry(kept)
        publishSummary(entriesOf(kept))
    }

    private fun entriesOf(reg: JSONObject): List<Triple<String, String, Long>> {
        val entries = ArrayList<Triple<String, String, Long>>()
        val keys = reg.keys()
        while (keys.hasNext()) {
            val o = reg.optJSONObject(keys.next()) ?: continue
            entries.add(Triple(o.optString("n"), o.optString("t"), o.optLong("ts")))
        }
        entries.sortByDescending { it.third }
        return entries
    }

    private fun publishSummary(entries: List<Triple<String, String, Long>>) {
        if (entries.size < 2) {
            manager().cancel(SUMMARY_ID)
            return
        }
        val newest = entries.first()

        val inbox = NotificationCompat.InboxStyle()
        for (e in entries.take(6)) inbox.addLine(boldLine(e.first, e.second))

        val summary = NotificationCompat.Builder(ctx, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ACCENT)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setGroup(GROUP_KEY)
            .setGroupSummary(true)
            .setAutoCancel(true)
            .setWhen(newest.third)
            .setShowWhen(true)
            .setNumber(entries.size)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setContentTitle("Komet")
            .setContentText(boldLine(newest.first, newest.second))
            .setStyle(inbox)
            .build()
        manager().notify(SUMMARY_ID, summary)
    }

    private fun boldLine(name: String, text: String): CharSequence {
        val sb = SpannableStringBuilder()
        sb.append(name)
        sb.setSpan(StyleSpan(Typeface.BOLD), 0, name.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        sb.append(": ")
        sb.append(text)
        return sb
    }

    private fun replyAction(
        notifId: Int,
        account: Int,
        chatId: Long,
        replyTo: Long?,
    ): NotificationCompat.Action {
        val payload = JSONObject()
            .put("c", account)
            .put("chat", chatId)
            .apply { if (replyTo != null) put("mid", replyTo) }
            .toString()
        val intent = Intent(FLN_ACTION_TAPPED).apply {
            setClassName(ctx, FLN_RECEIVER)
            putExtra("notificationId", notifId)
            putExtra("actionId", "reply")
            putExtra("payload", payload)
            putExtra("cancelNotification", false)
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            flags = flags or PendingIntent.FLAG_MUTABLE
        }
        val pi = PendingIntent.getBroadcast(ctx, notifId, intent, flags)
        val remoteInput = RemoteInput.Builder(FLN_INPUT_RESULT)
            .setLabel("Сообщение…")
            .build()
        return NotificationCompat.Action.Builder(R.drawable.ic_notification, "Ответить", pi)
            .addRemoteInput(remoteInput)
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
            .setAllowGeneratedReplies(true)
            .build()
    }

    private fun readAction(
        notifId: Int,
        account: Int,
        chatId: Long,
        messageId: Long,
        mark: Long,
    ): NotificationCompat.Action {
        val payload = JSONObject()
            .put("c", account)
            .put("chat", chatId)
            .put("mid", messageId)
            .put("mark", mark)
            .toString()
        val intent = Intent(ctx, MessageActionReceiver::class.java).apply {
            action = MessageActionReceiver.ACTION_MARK_READ
            putExtra(MessageActionReceiver.EXTRA_CHAT, chatId)
            putExtra(MessageActionReceiver.EXTRA_PAYLOAD, payload)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pi = PendingIntent.getBroadcast(ctx, notifId, intent, flags)
        return NotificationCompat.Action.Builder(
            R.drawable.ic_notification,
            ctx.getString(R.string.notif_mark_read),
            pi,
        )
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
            .setShowsUserInterface(false)
            .build()
    }

    private fun publishShortcut(id: String, chatId: Long, title: String, person: Person) {
        try {
            val intent = chatIntent(chatId).setAction(Intent.ACTION_VIEW)
            val shortcut = ShortcutInfoCompat.Builder(ctx, id)
                .setShortLabel(title)
                .setRank(LauncherShortcuts.conversationRank)
                .setLongLived(true)
                .setIntent(intent)
                .setPerson(person)
                .setIcon(person.icon)
                .setCategories(setOf(ShortcutInfo.SHORTCUT_CATEGORY_CONVERSATION))
                .setLocusId(LocusIdCompat(id))
                .build()
            ShortcutManagerCompat.pushDynamicShortcut(ctx, shortcut)
        } catch (e: Exception) {
            Log.w("KometFcm", "shortcut push failed: $e")
        }
    }

    private fun chatIntent(chatId: Long): Intent {
        val intent = LaunchIntents.app(ctx)
        intent.addFlags(
            Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP,
        )
        intent.putExtra(ChatNotifications.EXTRA_CHAT, chatId)
        return intent
    }

    private fun openIntent(notifId: Int, chatId: Long): PendingIntent {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(ctx, notifId, chatIntent(chatId), flags)
    }

    private fun activeIds(): Set<Int> = try {
        manager().activeNotifications.map { it.id }.toSet()
    } catch (e: Exception) {
        emptySet()
    }

    private fun pushPrefs() = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun loadHistory(chatId: Long): List<Hist> {
        val arr = try {
            JSONArray(pushPrefs().getString("hist_$chatId", "[]"))
        } catch (e: Exception) {
            JSONArray()
        }
        val out = ArrayList<Hist>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out.add(
                Hist(
                    o.optString("t"),
                    o.optString("k"),
                    o.optString("n"),
                    o.optLong("ts"),
                    o.optString("m"),
                    o.optBoolean("d"),
                ),
            )
        }
        return out
    }

    private fun saveHistory(chatId: Long, items: List<Hist>) {
        val arr = JSONArray()
        for (h in items) {
            arr.put(
                JSONObject()
                    .put("t", h.text)
                    .put("k", h.key)
                    .put("n", h.name)
                    .put("ts", h.ts)
                    .put("m", h.mid)
                    .put("d", h.deleted),
            )
        }
        pushPrefs().edit().putString("hist_$chatId", arr.toString()).apply()
    }

    private fun appendHistory(chatId: Long, item: Hist): List<Hist> {
        val items = ArrayList(loadHistory(chatId))
        items.add(item)
        while (items.size > HISTORY_LIMIT) items.removeAt(0)
        saveHistory(chatId, items)
        return items
    }

    private fun clearChat(chatId: Long) {
        pushPrefs().edit().remove("hist_$chatId").remove("meta_$chatId").apply()
    }

    private fun saveMeta(chatId: Long, meta: ChatMeta) {
        val json = JSONObject()
            .put("t", meta.title)
            .put("a", meta.account)
            .put("g", meta.group)
            .toString()
        pushPrefs().edit().putString("meta_$chatId", json).apply()
    }

    private fun loadMeta(chatId: Long): ChatMeta? {
        val raw = pushPrefs().getString("meta_$chatId", null) ?: return null
        return try {
            val o = JSONObject(raw)
            ChatMeta(o.optString("t"), o.optInt("a"), o.optBoolean("g"))
        } catch (e: Exception) {
            null
        }
    }

    private fun loadRegistry(): JSONObject = try {
        JSONObject(pushPrefs().getString("registry", "{}") ?: "{}")
    } catch (e: Exception) {
        JSONObject()
    }

    private fun saveRegistry(reg: JSONObject) {
        pushPrefs().edit().putString("registry", reg.toString()).apply()
    }

}

// Шторка гаснет сразу, а отметку на сервер отправляет фоновый изолят:
// для неё нужна сессия аккаунта, которой у натива нет.
class MessageActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_MARK_READ = "ru.komet.app.action.MARK_READ"
        const val EXTRA_CHAT = "chat"
        const val EXTRA_PAYLOAD = "payload"
    }

    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != ACTION_MARK_READ) return
        val chatId = intent.getLongExtra(EXTRA_CHAT, 0L)
        val payload = intent.getStringExtra(EXTRA_PAYLOAD)
        if (chatId == 0L || payload == null) return
        KometNotifier(ctx).markRead(chatId)
        val fln = Intent(CallConst.FLN_ACTION_TAPPED).apply {
            setClassName(ctx, CallConst.FLN_RECEIVER)
            putExtra("notificationId", (chatId and 0x7fffffff).toInt())
            putExtra("actionId", "read")
            putExtra("payload", payload)
        }
        try {
            ctx.sendBroadcast(fln)
        } catch (e: Exception) {
            Log.w("KometFcm", "mark read broadcast failed: ${e.message}")
        }
    }
}
