package cattivole.spectra

import android.app.Application
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch
import cattivole.spectra.platform.BleGattClient
import cattivole.spectra.platform.BleRadio
import cattivole.spectra.platform.CheckupLink
import cattivole.spectra.platform.CheckupProbes
import cattivole.spectra.platform.CheckupRechecker
import cattivole.spectra.platform.CheckupReminderDesk
import cattivole.spectra.platform.CheckupRunner
import cattivole.spectra.platform.DemoCheckupProbes
import cattivole.spectra.platform.DemoStayProbes
import cattivole.spectra.platform.DeviceBleScanner
import cattivole.spectra.platform.FileTextStore
import cattivole.spectra.platform.LanScanner
import cattivole.spectra.platform.LinkProbe
import cattivole.spectra.platform.PhoneCheckupProbes
import cattivole.spectra.platform.PhoneStayProbes
import cattivole.spectra.platform.PhoneWifiScanner
import cattivole.spectra.platform.StayProbes
import cattivole.spectra.platform.StayRunner
import cattivole.spectra.platform.TrafficSniffer
import cattivole.spectra.platform.TrapGuard
import cattivole.spectra.platform.WifiJoiner
import cattivole.spectra.platform.checkupReminderStore
import cattivole.spectra.platform.SensorLink
import cattivole.spectra.platform.UsbEspFlasher
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReminder
import cattivole.spectra.core.CheckupReminders
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.StayStore
import cattivole.spectra.core.HistoryStore
import cattivole.spectra.core.LinkStatus
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.NetworkStore
import cattivole.spectra.core.ReminderTap
import cattivole.spectra.core.SavedConnection
import cattivole.spectra.core.WebLinkNetwork
import cattivole.spectra.core.WifiProtection
import cattivole.spectra.ui.AwaitedResult
import cattivole.spectra.ui.awaitedResult
import cattivole.spectra.ui.eraseCheckupReports
import cattivole.spectra.ui.icon

class SpectraModel(app: Application) : AndroidViewModel(app) {
    /** Something is left of an earlier use of the app. Asked first of all, before anything below writes. */
    private val hadEarlierData = java.io.File(app.filesDir, "spectra-history.json").exists() ||
        app.getSharedPreferences("spectra-hosts", Context.MODE_PRIVATE).all.isNotEmpty()

    val store = NetworkStore()
    val history = HistoryStore(app)
    val radio = BleRadio(app)
    val link = SensorLink(app, store, radio, history)

    /** The sensors that stand guard. It outlives this model: its service goes on when the screens are gone. */
    val traps = TrapGuard.of(app)
    private val stopWatchingTraps = traps.observe { generation += 1 }
    private val takeScanner: (String) -> Unit = link::offer
    val phone = PhoneWifiScanner(app, store)
    val ble = DeviceBleScanner(app, radio, link)
    val gatt = BleGattClient(app)
    private val hostStore = object : cattivole.spectra.core.TextStore {
        private val prefs = app.getSharedPreferences("spectra-hosts", Context.MODE_PRIVATE)
        override fun read(key: String): String? = prefs.getString(key, null)
        override fun write(key: String, value: String) {
            prefs.edit().putString(key, value).apply()
        }
    }
    val lan = LanScanner(app, cattivole.spectra.core.KnownHosts(hostStore), cattivole.spectra.core.DeviceLabels(hostStore))

    /** What the NVD answered about devices' models and programs; a file, since the answers are long. */
    val vulnerabilities = cattivole.spectra.core.VulnerabilityShelf(
        object : cattivole.spectra.core.TextStore {
            private fun file(key: String) = java.io.File(app.filesDir, "$key.json")
            override fun read(key: String): String? = runCatching { file(key).takeIf { it.exists() }?.readText() }.getOrNull()
            override fun write(key: String, value: String) {
                runCatching { file(key).writeText(value) }
            }
        },
    ) { generation += 1 }

    fun lookUpVulnerabilities(questions: List<cattivole.spectra.core.VulnQuery>, again: Boolean) {
        viewModelScope.launch { vulnerabilities.lookUp(questions, again) { cattivole.spectra.platform.NvdClient.ask(it) } }
    }

    /** The web pages of devices the user kept. */
    val webLinks = cattivole.spectra.core.WebLinks(hostStore, icon = { it.icon().name })
    val traffic = TrafficSniffer(app)
    val connection = LinkProbe(app, lan)
    val speed = cattivole.spectra.platform.SpeedTester(app) { connection.currentNetwork() }
    val usb = UsbEspFlasher(app)
    val wifiJoiner = WifiJoiner(app)

    /** The capture last decoded and the traffic last handed over, for the assistant to talk about. */
    val captures = cattivole.spectra.assistant.CaptureShelf()
    val assistantSources = cattivole.spectra.assistant.AssistantSources(this, captures)

    /** The on-device assistant. Created the first time anything needs it: its tab or a ✨ button. */
    val assistant: cattivole.spectra.assistant.AssistantModel by lazy {
        cattivole.spectra.assistant.AssistantModel(app, viewModelScope, assistantSources).also { model ->
            model.onDownloadsActive = { active ->
                val intent = android.content.Intent(app, cattivole.spectra.platform.AssistantDownloadService::class.java)
                if (active) androidx.core.content.ContextCompat.startForegroundService(app, intent) else app.stopService(intent)
            }
        }
    }

    var generation by mutableIntStateOf(0)
        private set

    private val checkupFiles = FileTextStore(app.filesDir)

    /** The checkups made, and what is remembered between them. */
    var checkups = CheckupStore(
        checkupFiles,
        disk = FileTextStore.disk,
        main = androidx.core.content.ContextCompat.getMainExecutor(app),
        eraseCopies = checkupFiles::erase,
        findCopies = checkupFiles::has,
    )
        private set
    private var checkupProbes: CheckupProbes = PhoneCheckupProbes(app, lan, connection, ble, wifiJoiner) { wifiProtection }
    var checkup = checkupRunner()
        private set

    private fun checkupRunner() = CheckupRunner(
        viewModelScope, checkupProbes, known = checkups::known, time = android.os.SystemClock::elapsedRealtime,
        isBusy = { stay.running },
        finished = { record, hosts ->
            checkups.add(record, hosts)
            reminders.checkupFinished(record)
        },
    )

    /** The last check of a hotel room or a rental, apart from the checkups. */
    var stays = StayStore(
        checkupFiles,
        disk = FileTextStore.disk,
        main = androidx.core.content.ContextCompat.getMainExecutor(app),
        eraseCopies = checkupFiles::erase,
        findCopies = checkupFiles::has,
    )
        private set
    private var stayProbes: StayProbes = PhoneStayProbes(app, lan, ble, link, store, checkupProbes)
    var stay = stayRunner()
        private set

    /** Another look at one finding of the last checkup. */
    var recheck = checkupRechecker()
        private set

    private fun checkupRechecker() = CheckupRechecker(viewModelScope, checkups, checkupProbes, isBusy = { checkupUnderway || stay.running })

    private fun stayRunner() = StayRunner(
        viewModelScope, stayProbes, time = android.os.SystemClock::elapsedRealtime, isBusy = { checkupUnderway }, finished = stays::add,
    )

    /** The network the phone is on, for the question before a hotel check. Sends nothing. */
    suspend fun stayNetwork(): CheckupLink = stayProbes.link()

    /**
     * Starts a hotel check: only with [agreed] is the network of [link] touched. In a [newPlace] the marks of the room
     * begin anew. One thing runs at a time: false when a checkup is on.
     */
    fun startStay(link: CheckupLink, agreed: Boolean, newPlace: Boolean): Boolean {
        if (!stay.start(link, agreed)) return false
        recheck.stop()
        stays.begin(newPlace)
        return true
    }

    private val reminderDesk = CheckupReminderDesk(app)

    /** The reminder that it is time for a checkup. */
    var reminders = CheckupReminders(checkupReminderStore(app), reminderDesk) { generation += 1 }
        private set

    /** A tap on that reminder. */
    val reminderTap = ReminderTap()

    /** A tap on a notice about a trap. */
    val sensorTap = ReminderTap()

    /** The end of the last saved checkup; null when there is none. */
    private val lastCheckup: Long? get() = checkups.document.checkups.firstOrNull()?.finishedAt

    /** The checkups were read, or one was saved or deleted: the reminder speaks of the last one. */
    private fun tellReminders() {
        val last = lastCheckup
        when {
            !checkups.loaded -> return
            !remindersOpened -> reminders.opened(last)
            last != remindersTold -> reminders.plan(last)
        }
        remindersOpened = true
        remindersTold = last
    }

    private var remindersOpened = false
    private var remindersTold: Long? = null

    fun remind(on: Boolean) = reminders.turn(on, lastCheckup)

    fun changeReminder(
        period: CheckupReminder.Period = reminders.setting.period,
        hour: Int = reminders.setting.hour,
        minute: Int = reminders.setting.minute,
    ) = reminders.change(lastCheckup, period, hour, minute)

    private val prefs = app.getSharedPreferences("spectra", Context.MODE_PRIVATE)

    /** The lock of the whole app; off until the user turns it on. */
    val lock = cattivole.spectra.core.AppLock(cattivole.spectra.platform.AppLockPrefs(prefs))

    /** When on, finished Wi‑Fi/LAN/Bluetooth scans are kept in History on their own. */
    var autosaveHistory: Boolean
        get() = prefs.getBoolean(AUTOSAVE_HISTORY, true)
        set(value) {
            prefs.edit().putBoolean(AUTOSAVE_HISTORY, value).apply()
            generation += 1
        }

    /** The tab the app was left on; the app opens on it again. The screenshot demo neither reads nor moves it. */
    var lastTab: String?
        get() = if (demo) null else prefs.getString(LAST_TAB, null)
        set(value) {
            if (!demo) prefs.edit().putString(LAST_TAB, value).apply()
        }

    /** Whether this is the very first start: the app then opens on the checkup. */
    val isFirstStart: Boolean get() = !demo && lastTab == null && !hadEarlierData

    /** The accesses the app misses have been shown before a checkup: it does not ask about them each time. */
    var checkupAccessSettled: Boolean
        get() = prefs.getBoolean(CHECKUP_ACCESS, false)
        private set(value) = prefs.edit().putBoolean(CHECKUP_ACCESS, value).apply()

    /** Android has been asked for the accesses. */
    var accessAsked: Boolean
        get() = prefs.getBoolean(ACCESS_ASKED, false)
        set(value) = prefs.edit().putBoolean(ACCESS_ASKED, value).apply()

    /** The Wi‑Fi tab has said what it needs the accesses for: it does so once. */
    var wifiAccessExplained: Boolean
        get() = prefs.getBoolean(WIFI_ACCESS_EXPLAINED, false)
        set(value) = prefs.edit().putBoolean(WIFI_ACCESS_EXPLAINED, value).apply()

    /** The network the phone is on and whose it is by the user's word; null when that has not been said. */
    suspend fun checkupNetwork(): Pair<CheckupLink, Boolean?> {
        while (!checkups.loaded) kotlinx.coroutines.delay(20)
        val link = checkupProbes.link()
        return link to checkups.known(link.network)?.own
    }

    private var beginning: kotlinx.coroutines.Job? = null

    /** A checkup runs, or is about to. */
    val checkupUnderway: Boolean get() = checkup.running || beginning?.isActive == true

    /** The checkups there were when a new one was asked for from an old result: what comes after them opens by itself. */
    private var resultAwaitedAfter: Set<String>? = null

    /** The checkup's tab is in front, and the user has [watched] it run to the end there or not. Whether the result asked for from an old one opens now. */
    fun settleAwaitedResult(watched: Boolean): Boolean {
        val next = awaitedResult(resultAwaitedAfter, checkupUnderway, watched, checkups.latest?.id)
        if (next != AwaitedResult.WAIT) resultAwaitedAfter = null
        return next == AwaitedResult.OPEN
    }

    /**
     * Starts a checkup at once when nothing stands in its way; otherwise [prepare] shows what does. With [opensResult]
     * its result opens when it ends; without, the top of the tab changes and nothing else.
     */
    fun beginCheckup(opensResult: Boolean = false, prepare: () -> Unit) {
        if (checkupUnderway || stay.running) return
        resultAwaitedAfter = if (opensResult) checkups.ids else null
        beginning = viewModelScope.launch {
            val (link, own) = checkupNetwork()
            val settled = checkupAccessSettled || demo || cattivole.spectra.platform.Permissions.missing(getApplication()).isEmpty()
            if (settled && (!link.isLocal || own != null)) startCheckup(link, own) else prepare()
        }
    }

    /** [own] is null when the question was passed over: the network then counts as someone else's, for this time. */
    fun startCheckup(link: CheckupLink, own: Boolean?) {
        if (stay.running) return
        checkupAccessSettled = true
        // A checkup looks at everything anyway.
        recheck.stop()
        checkup.start(if (own == true) CheckupPlace.OWN else CheckupPlace.FOREIGN, link)
    }

    /** With the report made of one of them, which may have names in it. */
    fun deleteAllCheckups() {
        reminders.checkupDeleted(null, checkups.document.checkups)
        checkups.deleteAll()
        stays.deleteAll()
        viewModelScope.launch { eraseCheckupReports(getApplication()) }
    }

    /** With the report that is kept, whichever checkup it is of: the user is clearing up. */
    fun deleteCheckup(id: String) {
        reminders.checkupDeleted(id, checkups.document.checkups)
        checkups.delete(id)
        viewModelScope.launch { eraseCheckupReports(getApplication()) }
    }

    fun answerCheckup(link: CheckupLink, own: Boolean) {
        link.network?.let { checkups.answer(it, own) }
    }

    /** Hosts marked Trusted leave the LAN list unless a search is on. */
    var hideTrustedHosts: Boolean
        get() = prefs.getBoolean(HIDE_TRUSTED, false)
        set(value) {
            prefs.edit().putBoolean(HIDE_TRUSTED, value).apply()
            generation += 1
        }

    /** The background watch of this network is on (see `NetworkWatcher`). */
    val watchingNetwork: Boolean
        get() {
            generation
            return cattivole.spectra.platform.NetworkWatcher.isOn(getApplication())
        }

    /** Turns the background watch on for the network the phone is on, or off. [done] gets why it could not, if so. */
    fun watchNetwork(on: Boolean, done: (String?) -> Unit = {}) {
        val app = getApplication<android.app.Application>()
        if (!on) {
            cattivole.spectra.platform.NetworkWatcher.turnOff(app)
            generation += 1
            done(null)
            return
        }
        val scanned = lan.hasBaseline
        viewModelScope.launch {
            val problem = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                cattivole.spectra.platform.NetworkWatcher.turnOn(app, lan, scanned)
            }
            generation += 1
            done(problem)
        }
    }

    /** A finished LAN scan that found hosts new to the network posts a notification. */
    var notifyNewDevices: Boolean
        get() = prefs.getBoolean(NOTIFY_NEW, true)
        set(value) {
            prefs.edit().putBoolean(NOTIFY_NEW, value).apply()
            generation += 1
        }

    /** The network of the last LAN scan, as the kept web pages remember it. */
    val webLinkNetwork: WebLinkNetwork
        get() = WebLinkNetwork(lan.networkKey, lan.networkKeys, wifiJoiner.currentSsid ?: lan.networkLabel)

    /** Keeps the web page on this port of a host, or drops it. True when it is kept now. */
    fun toggleWebLink(device: cattivole.spectra.core.LanDevice, port: Int): Boolean =
        webLinks.toggle(device, port, webLinkNetwork).also { generation += 1 }

    fun editWebLink(id: String, name: String, address: String, icon: String?, color: cattivole.spectra.core.WebLinkColor?) {
        webLinks.edit(id, name, address, icon, color)
        generation += 1
    }

    fun reorderWebLinks(ids: List<String>) {
        webLinks.reorder(ids)
        generation += 1
    }

    fun removeWebLink(id: String) {
        webLinks.remove(id)
        generation += 1
    }

    /** The kept web pages take the new addresses and names of their devices. */
    fun followWebLinks() {
        webLinks.follow(lan.devices, webLinkNetwork)
        generation += 1
    }

    /** BSSIDs and Bluetooth addresses the user is watching for. */
    val watchedIds: Set<String>
        get() = prefs.getStringSet(WATCHED, emptySet()) ?: emptySet()

    fun isWatched(id: String): Boolean = watchedIds.contains(id)

    fun toggleWatch(id: String) {
        val next = watchedIds.toMutableSet()
        if (!next.add(id)) next.remove(id)
        prefs.edit().putStringSet(WATCHED, next).apply()
        link.setWatched(next)
        generation += 1
    }

    /** Whether to warn that the Wi-Fi the phone is on has no password. */
    val onOpenWifi: Boolean get() = wifiProtection == WifiProtection.OPEN

    /** The person told the checkup that the Wi-Fi the phone is on is theirs. */
    val isOwnCurrentWifi: Boolean
        get() = (store.networks().values + store.phoneSightings()).firstOrNull { wifiJoiner.isCurrent(it) }
            ?.let { checkups.isOwn(it.revealedSsid ?: it.latest.ssid) } == true

    /** How the Wi-Fi the phone is on is protected; null when it was not heard, or heard in two ways. */
    private val wifiProtection: WifiProtection?
        get() {
            val all = store.networks().values + store.phoneSightings()
            val joined = all.firstOrNull { wifiJoiner.isCurrent(it) } ?: return null
            val name = joined.revealedSsid ?: joined.latest.ssid
            return WifiProtection.of(
                joined.latest.auth,
                savedPassword = name?.let(link::knownPassword),
                heard = all.filter { name != null && (it.revealedSsid ?: it.latest.ssid) == name }.map { it.latest.auth },
            )
        }

    private var lastWifiScan = 0
    private var lastLanScan: Long? = null
    private var savedCheckAt = 0L
    private var savedRevision = 0

    init {
        // Up to 2.3.0 the app asked for the accesses at every start. Settled at the first start of a later one: by the
        // second a new installation has data too.
        if (!prefs.contains(ACCESS_ASKED)) accessAsked = hadEarlierData || prefs.contains(LAST_TAB)
        // Before anything listens: the lists may start filling before any screen shows, and the saved sessions are
        // read from disk meanwhile.
        store.earlier = { history.sightings.first(it) }
        ble.earlier = { history.sightings.firstBluetooth(it) }
        lan.earlier = { device, networks -> history.sightings.first(device, networks) }
        history.onSightings = {
            store.datesChanged()
            ble.datesChanged()
            lan.datesChanged()
        }
        link.setWatched(watchedIds)
        link.onTrap = traps::take
        traps.onScanner = takeScanner
        val bump = {
            generation += 1
            autosaveOnScanFinish()
        }
        store.observe(bump)
        history.observe(bump)
        link.observe(bump)
        phone.observe(bump)
        ble.observe(bump)
        gatt.observe(bump)
        lan.observe(bump)
        traffic.observe(bump)
        connection.observe {
            bump()
            saveFinishedConnection()
        }
        usb.observe(bump)
        speed.observe { generation += 1 }
        observeCheckups()
        radio.onAdapterChange { ble.availabilityChanged() }
        lan.helper = link
        lan.wifiName = { wifiJoiner.currentSsid }
        lan.wifiNameOf = wifiJoiner::ssid
        // Rows that leave the live lists stay in History.
        store.onEvict = { gone -> if (autosaveHistory) history.upsertNetworks(gone, PHONE_SOURCE) }
        ble.onEvict = { gone -> if (autosaveHistory) history.upsertBluetooth(gone, PHONE_SOURCE) }
        ble.keep = { gatt.deviceAddress }
        wifiJoiner.onJoined = { ssid, password -> link.rememberJoined(ssid, password) }
        wifiJoiner.start()
        connection.watch()
        phone.start()
        // Without its ✨ button the assistant still reads the Traffic screen: the live list, or the newest saved session.
        captures.library = cattivole.spectra.assistant.TrafficLibrary(
            live = { traffic.flows },
            saved = { traffic.saved },
            recording = { traffic.running },
            body = traffic::body,
        )
        captures.recordedTraffic = {
            val flows = traffic.flows
            if (flows.isNotEmpty()) {
                cattivole.spectra.assistant.CaptureShelf.Recording(
                    if (traffic.running) cattivole.spectra.ui.tr("Recording in progress") else cattivole.spectra.ui.tr("Current recording"),
                    flows,
                    flows.maxOf { it.lastAt },
                )
            } else {
                traffic.saved.firstOrNull()?.let { session ->
                    cattivole.spectra.assistant.CaptureShelf.Recording(cattivole.spectra.ui.tr("Saved session of %s", cattivole.spectra.ui.dateTime(session.stoppedAt)), session.flows, session.stoppedAt)
                }
            }
        }
    }

    /**
     * Folds whatever each source has found into its History session. Each
     * upsert is silent and no-ops when there is nothing to save, so it is safe
     * to call often.
     */
    fun autosave() {
        if (!autosaveHistory) return
        history.upsertNetworks(store, PHONE_SOURCE)
        history.upsertLan(lan.devices, lan.networkKey, lan.networkLabel, PHONE_SOURCE)
        history.upsertBluetooth(ble.heard.values, PHONE_SOURCE)
    }

    /** A finished connection check joins today's LAN session for this network. */
    private fun saveFinishedConnection() {
        if (!autosaveHistory) return
        if (connection.running) return
        val report = connection.report ?: return
        if (report.status == null || report.status == LinkStatus.NO_NETWORK || report.status == LinkStatus.VPN_ONLY) return
        if (report.checkedAt == savedCheckAt && connection.revision == savedRevision) return
        val saved = SavedConnection.from(report, connection.viaVpn, connection.route == cattivole.spectra.core.ProbeRoute.CELLULAR) ?: return
        savedCheckAt = report.checkedAt
        savedRevision = connection.revision
        history.upsertConnection(saved, lan.networkKey, lan.networkLabel, PHONE_SOURCE)
    }

    /** Enrich the open sessions when a Wi‑Fi or LAN sweep completes. */
    private fun autosaveOnScanFinish() {
        var finished = false
        if (store.scanCount != lastWifiScan) {
            lastWifiScan = store.scanCount
            finished = true
        }
        if (lan.lastScanDate != lastLanScan) {
            lastLanScan = lan.lastScanDate
            finished = true
            announceNewDevices()
            followWebLinks()
        }
        if (finished) autosave()
    }

    private fun announceNewDevices() {
        // The checkup tells about newcomers itself, on the user's own network: elsewhere it does not look for devices.
        if (!notifyNewDevices || lan.lastScanDate == null || checkup.runsAtHome) return
        val fresh = lan.lastVerdict?.newIps.orEmpty().mapNotNull { ip -> lan.devices.firstOrNull { it.ipAddress == ip } }
        cattivole.spectra.platform.NewDeviceNotifier.notify(getApplication(), fresh, lan.networkLabel)
    }

    /** Showing made-up data for screenshots ([DemoMode]); nothing is scanned. */
    var demo: Boolean = false
        private set

    fun startDemo() {
        if (demo) return
        demo = true
        DemoMode.start(this, viewModelScope)
        checkups = CheckupStore()
        checkupProbes = DemoCheckupProbes(lan, viewModelScope)
        checkup = checkupRunner()
        stays = StayStore()
        stayProbes = DemoStayProbes(lan)
        stay = stayRunner()
        recheck.stop()
        recheck = checkupRechecker()
        reminders = CheckupReminders(MemoryTextStore()) { generation += 1 }
        observeCheckups()
    }

    private fun observeCheckups() {
        checkups.observe {
            generation += 1
            tellReminders()
        }
        checkup.observe {
            generation += 1
            CheckupReminderDesk.checkupRunning = checkup.running
        }
        stays.observe { generation += 1 }
        stay.observe { generation += 1 }
        recheck.observe { generation += 1 }
    }

    fun onForeground() {
        link.resumeFromForeground()
        traps.refresh()
        ble.resumeIfWanted()
        if (ble.state is cattivole.spectra.platform.DeviceBleScanner.State.Unavailable) ble.availabilityChanged()
        phone.refresh()
        usb.refresh()
        // The location may have been allowed in the system's settings meanwhile.
        if (wifiJoiner.currentSsid == null) wifiJoiner.restart()
        checkups.readAgain()
        stays.readAgain()
        if (checkups.loaded) reminders.opened(lastCheckup)
        if (reminders.setting.on && !demo) reminderDesk.nameChannel()
    }

    /** The permission dialog closed, or the user came back from Settings. */
    fun permissionsChanged() {
        link.refreshAvailability(connectSaved = true)
        traps.refresh()
        radio.retry()
        ble.availabilityChanged()
        phone.refresh()
        // Android names the network only to a listener that was set up with the location allowed.
        wifiJoiner.restart()
    }

    /** [leaving] is false when the screen is only being rebuilt, after a rotation or a fold. */
    fun onBackground(leaving: Boolean = true) {
        if (leaving) {
            beginning?.cancel()
            checkup.interrupt()
            stay.interrupt()
            recheck.stop()
        }
        autosave()
        ble.suspend()
        // Letting go of it would end the listening to the air, although nobody has left.
        if (!keepsSensor(leaving, stay.running)) link.releaseForBackground()
    }

    override fun onCleared() {
        stopWatchingTraps()
        // A new screen may have taken this place already.
        if (traps.onScanner === takeScanner) traps.onScanner = {}
        checkup.interrupt()
        stay.interrupt()
        recheck.stop()
        phone.stop()
        wifiJoiner.stop()
        gatt.disconnect()
        ble.shutdown()
        lan.stop()
        traffic.close()
        connection.stop()
        connection.unwatch()
        speed.close()
        link.close()
        usb.close()
        radio.stop()
    }

    private companion object {
        /** English key; the UI translates it through `sourceName`, like iOS. */
        const val PHONE_SOURCE = "This phone"
        const val AUTOSAVE_HISTORY = "autosaveHistory"
        const val LAST_TAB = "lastTab"
        const val CHECKUP_ACCESS = "checkupAccessSettled"
        const val ACCESS_ASKED = "accessAsked"
        const val WIFI_ACCESS_EXPLAINED = "wifiAccessExplained"
        const val WATCHED = "watchedIds"
        const val HIDE_TRUSTED = "hideTrustedHosts"
        const val NOTIFY_NEW = "notifyNewDevices"
    }
}

/** Whether the sensor stays connected while the screen is gone: only over a rebuilding of it, and only for a hotel check. */
internal fun keepsSensor(leaving: Boolean, isStayRunning: Boolean): Boolean = !leaving && isStayRunning
