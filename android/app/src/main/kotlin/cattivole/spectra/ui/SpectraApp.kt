package cattivole.spectra.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.Lan
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.VerifiedUser
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material.icons.outlined.Bluetooth
import androidx.compose.material.icons.outlined.Lan
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.navigation
import androidx.navigation.compose.rememberNavController
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.FirstTab
import cattivole.spectra.core.HistoryArea
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.ReminderTap
import cattivole.spectra.platform.Permissions
import kotlinx.coroutines.launch

/**
 * Each tab is its own graph, so it keeps its back stack while another tab is open.
 * There is no shared History tab: each tab with saved scans opens its own history ([area]).
 */
private enum class Tab(
    val graph: String,
    val start: String,
    val label: () -> String,
    val selected: ImageVector,
    val idle: ImageVector,
    val area: HistoryArea? = null,
) {
    // Called the Assistant and the last one before it went first: phones have the tab saved by that route.
    Checkup(CHECKUP_GRAPH, "assistant", { tr("Checkup") }, Icons.Filled.VerifiedUser, Icons.Outlined.VerifiedUser),
    Networks("wifi-tab", "networks", { "Wi‑Fi" }, Icons.Filled.Wifi, Icons.Outlined.Wifi, HistoryArea.WIFI),
    Lan("lan-tab", "lan", { "LAN" }, Icons.Filled.Lan, Icons.Outlined.Lan, HistoryArea.LAN),
    // Checks of the way out: connection, link, speed, route and the phone's own traffic.
    Internet("internet-tab", "internet", { tr("Internet") }, Icons.Filled.Public, Icons.Outlined.Public, HistoryArea.INTERNET),
    Bluetooth("bluetooth-tab", "bluetooth", { "Bluetooth" }, Icons.Filled.Bluetooth, Icons.Outlined.Bluetooth, HistoryArea.BLUETOOTH);

    /** Where this tab shows a summary card: each tab has its own copy of the screen (see [Navigator.card]). */
    val cardRoute: String get() = "$start/card"

    /** This tab's history list; a session opens under it at `historyRoute/{id}`. */
    val historyRoute: String get() = "$start/history"

    /** The licenses, opened from this tab's history menu. */
    val licensesRoute: String get() = "$start/licenses"

    /** The app lock's settings, opened from the Sensor screen's menu and the Checkup tab's. */
    val lockRoute: String get() = "$start/lock"

    companion object {
        fun of(area: HistoryArea): Tab = entries.first { it.area == area }
    }
}

internal const val CHECKUP_GRAPH = "assistant-tab"
private const val CHECKUP = "assistant/checkup"
private const val PAST_CHECKUPS = "assistant/checkups"
private const val STAY = "assistant/stay"

/** Where a screen goes next. One object so screens do not each take five lambdas. */
class Navigator(private val nav: NavHostController) : cattivole.spectra.assistant.ui.AssistantNav {
    override fun back() {
        nav.popBackStack()
    }


    /** A summary card opens in the tab it was asked from, so going back returns to that screen. */
    override fun card(id: java.util.UUID) {
        val hierarchy = nav.currentBackStackEntry?.destination?.hierarchy?.mapNotNull { it.route }?.toList().orEmpty()
        val tab = Tab.entries.firstOrNull { it.graph in hierarchy } ?: Tab.Checkup
        nav.navigate("${tab.cardRoute}/$id")
    }

    override fun models() = nav.navigate("assistant/models")

    override fun internet() = nav.navigate("assistant/internet")

    override fun searches() = nav.navigate("assistant/searches")

    override fun search(id: String) = nav.navigate("assistant/searches/${Uri.encode(id)}")

    override fun checkupPreparation() = nav.navigate("assistant/checkup/before") { launchSingleTop = true }

    override fun checkupResult() = nav.navigate(CHECKUP) { launchSingleTop = true }

    /** The devices one action of a checkup is about. */
    fun checkupDevices(id: String, rule: String) = nav.navigate("assistant/checkup/devices/${Uri.encode(id)}/$rule")

    /** The list of past checkups. One that is open below comes back instead of opening again. */
    override fun pastCheckups() {
        if (!nav.popBackStack(PAST_CHECKUPS, inclusive = false)) nav.navigate(PAST_CHECKUPS) { launchSingleTop = true }
    }

    fun pastCheckup(id: String) = nav.navigate("$PAST_CHECKUPS/${Uri.encode(id)}") { launchSingleTop = true }

    /** The open checkup is gone: the list is what remains, wherever it was opened from. */
    fun leaveDeletedCheckup() {
        if (!nav.popBackStack(PAST_CHECKUPS, inclusive = false)) nav.navigate(PAST_CHECKUPS) { popUpTo(Tab.Checkup.start) }
    }

    override fun stay() = nav.navigate(STAY) { launchSingleTop = true }

    override fun stayPreparation(newPlace: Boolean) = nav.navigate("$STAY/before/$newPlace") { launchSingleTop = true }

    /** The check has begun: its screen takes the place of the preparation. */
    fun stayStarted() {
        if (!nav.popBackStack(STAY, inclusive = false)) nav.navigate(STAY) { popUpTo(Tab.Checkup.start) }
    }

    /** When and how often to be reminded of a checkup. */
    fun checkupReminders() = nav.navigate("assistant/reminders") { launchSingleTop = true }

    /** The reminder was tapped: the checkup's tab and, if there is one, what the last checkup came to. Nothing starts. */
    fun checkupFromReminder(underway: Boolean, hasCheckup: Boolean) {
        val landing = ReminderTap.landing(underway, hasCheckup, atResult = nav.currentBackStackEntry?.destination?.route == CHECKUP)
        if (landing == ReminderTap.Landing.STAY) return
        if (currentTab() != Tab.Checkup) openTab(nav, Tab.Checkup)
        // The tab comes back as it was left; now its first screen is wanted.
        openTab(nav, Tab.Checkup)
        if (landing == ReminderTap.Landing.RESULT) checkupResult()
    }

    /** Back to the checkup at the top of its tab. */
    fun checkupHeader() {
        nav.popBackStack(Tab.Checkup.start, inclusive = false)
    }

    fun openLan() = openTab(nav, Tab.Lan)

    fun openBluetooth() = openTab(nav, Tab.Bluetooth)

    /** A ✨ button: a summary card about what this screen shows — the findings at once, the model's words under them. */
    fun summary(model: cattivole.spectra.SpectraModel, subject: cattivole.spectra.assistant.CardSubject) {
        if (!cattivole.spectra.assistant.AssistantModel.isSupported) return
        kotlinx.coroutines.MainScope().launch { model.assistant.cards.open(subject)?.let(::card) }
    }

    fun network(id: MacAddress, entry: String? = null) =
        nav.navigate(if (entry == null) "network/${id.routeId()}" else "saved/network/${Uri.encode(entry)}/${id.routeId()}")

    fun client(mac: MacAddress, entry: String? = null) =
        nav.navigate(if (entry == null) "client/${mac.routeId()}" else "saved/client/${Uri.encode(entry)}/${mac.routeId()}")

    fun host(ip: String, entry: String? = null) =
        nav.navigate(if (entry == null) "host/${Uri.encode(ip)}" else "saved/host/${Uri.encode(entry)}/${Uri.encode(ip)}")

    fun connection() = nav.navigate("connection")

    fun linkCheck() = nav.navigate("link-check")

    fun speedTest() = nav.navigate("speed-test")

    fun traceRoute() = nav.navigate("trace-route")

    fun traffic() = nav.navigate("traffic")

    fun trafficList() = nav.navigate("traffic/list")

    /** One endpoint of the live recording or of a saved one, by its key. Encoded twice: a path can hold `%2F` itself. */
    fun trafficEndpoint(key: String, session: String? = null) {
        val name = Uri.encode(Uri.encode(key))
        nav.navigate(if (session == null) "traffic/endpoint/$name" else "traffic/saved/${Uri.encode(session)}/endpoint/$name")
    }

    /** The text put in `TrafficSniffer.openText`. */
    fun trafficText() = nav.navigate("traffic/text")

    /** The encoded value put in `TrafficSniffer.openedValues` under this number. */
    fun trafficValue(number: Int) = nav.navigate("traffic/value/$number")

    fun trafficDecode() = nav.navigate("traffic/decode")

    fun savedTraffic(id: String) = nav.navigate("traffic/saved/${Uri.encode(id)}")

    fun savedTrafficList() = nav.navigate("traffic/sessions")

    fun trafficFlow(id: Long, exchange: Int? = null) =
        nav.navigate(if (exchange == null) "traffic/flow/$id" else "traffic/flow/$id/e/$exchange")

    fun savedTrafficFlow(session: String, id: Long, exchange: Int? = null) =
        nav.navigate(
            if (exchange == null) "traffic/saved/${Uri.encode(session)}/flow/$id"
            else "traffic/saved/${Uri.encode(session)}/flow/$id/e/$exchange",
        )

    fun trafficBody(id: Long, exchange: Int, session: String? = null, request: Boolean) {
        val side = if (request) "req" else "res"
        nav.navigate(
            if (session == null) "traffic/flow/$id/e/$exchange/body/$side"
            else "traffic/saved/${Uri.encode(session)}/flow/$id/e/$exchange/body/$side",
        )
    }

    override fun trafficHosts() = nav.navigate("traffic/hosts")

    override fun trafficRepeat() = nav.navigate("traffic/repeat")

    fun trafficThrottle() = nav.navigate("traffic/throttle")

    fun trafficMapLocal() = nav.navigate("traffic/map")

    override fun trafficMapRule(id: String?) = nav.navigate(if (id == null) "traffic/map/new" else "traffic/map/rule/${Uri.encode(id)}")

    fun trafficMessage(id: Long, exchange: Int, number: Int, session: String? = null) =
        nav.navigate(
            if (session == null) "traffic/flow/$id/e/$exchange/ws/$number"
            else "traffic/saved/${Uri.encode(session)}/flow/$id/e/$exchange/ws/$number",
        )

    fun savedConnection(entry: String, checkedAt: Long) =
        nav.navigate("saved/connection/${Uri.encode(entry)}/$checkedAt")

    fun ble(address: String, entry: String? = null) =
        nav.navigate(if (entry == null) "ble/${Uri.encode(address)}" else "saved/ble/${Uri.encode(entry)}/${Uri.encode(address)}")

    fun channels() = nav.navigate("channels")
    fun savedNetworks() = nav.navigate("saved-networks")
    fun webLinks() = nav.navigate("web-links")
    fun pcap() = nav.navigate("pcap")

    /** Decodes the sensor's last raw capture, shown under [name]. */
    fun decodeCapture(name: String) = nav.navigate("capture-pcap/${Uri.encode(name)}")
    /** The saved sessions of [area]'s tab. */
    fun history(area: HistoryArea) = nav.navigate(Tab.of(area).historyRoute)

    /** One saved session, as [area]'s tab shows it. */
    fun history(area: HistoryArea, id: String) = nav.navigate("${Tab.of(area).historyRoute}/${Uri.encode(id)}")
    fun sensorTab() = nav.navigate("sensor")

    /** A sensor that stands guard, the page of its settings and one of its guests. */
    fun trap(id: String) = nav.navigate("trap/${Uri.encode(id)}") { launchSingleTop = true }
    fun trapSetup(id: String) = nav.navigate("trap/${Uri.encode(id)}/setup") { launchSingleTop = true }
    override fun trapGuest(id: String, visitor: String) = nav.navigate("trap/${Uri.encode(id)}/guest/${Uri.encode(visitor)}") { launchSingleTop = true }

    fun trapNtfy(id: String) = nav.navigate("trap/${Uri.encode(id)}/ntfy") { launchSingleTop = true }

    fun trapBait(id: String, bait: String) = nav.navigate("trap/${Uri.encode(id)}/bait/${Uri.encode(bait)}") { launchSingleTop = true }

    /** A notice about a trap was tapped: the Sensor screen opens over any tab. A page of a trap that is open stays. */
    fun sensorFromNotice() {
        val route = nav.currentBackStackEntry?.destination?.route.orEmpty()
        if (route != "sensor" && !route.startsWith("trap/")) sensorTab()
    }

    /** The licenses open inside the tab whose history menu asked for them. */
    fun licenses() = nav.navigate(currentTab().licensesRoute)
    fun license(index: Int) = nav.navigate("${currentTab().licensesRoute}/$index")
    override fun appLock() = nav.navigate(currentTab().lockRoute)

    private fun currentTab(): Tab {
        val hierarchy = nav.currentBackStackEntry?.destination?.hierarchy?.mapNotNull { it.route }?.toList().orEmpty()
        return Tab.entries.firstOrNull { it.graph in hierarchy } ?: Tab.Networks
    }
}

@Composable
fun SpectraApp(model: SpectraModel) {
    val context = LocalContext.current
    var prompted by remember { mutableStateOf(false) }
    /** Android will show no question any more, and nothing but the settings is left. The checkup goes on without them. */
    var opensSettings by remember { mutableStateOf(false) }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        model.permissionsChanged()
        val left = Permissions.missing(context)
        if (opensSettings && left.isNotEmpty() && !Permissions.mayAskAgain(context, left)) Permissions.openSettings(context)
        opensSettings = false
    }
    /** [insists] is a tap on what does not work without the access. */
    val requestPermissions = { insists: Boolean ->
        val missing = Permissions.missing(context)
        val showDialog = Permissions.mayAskAgain(context, missing)
        when {
            missing.isEmpty() -> model.permissionsChanged()
            prompted && !showDialog -> Permissions.openSettings(context)
            else -> {
                prompted = true
                model.accessAsked = true
                opensSettings = insists && !showDialog
                permissions.launch(missing.toTypedArray())
            }
        }
    }
    val nav = rememberNavController()
    val navigator = remember(nav) { Navigator(nav) }
    val entry = nav.currentBackStackEntryAsState().value
    val currentTab = Tab.entries.firstOrNull { tab -> entry?.destination?.hierarchy?.any { it.route == tab.graph } == true }

    // Kept for as long as this back stack: it is built on the first tab.
    val start = rememberSaveable {
        val last = Tab.entries.firstOrNull { it.graph == model.lastTab }
        FirstTab.choose(last, hasEarlierData = !model.isFirstStart, checkup = Tab.Checkup, usual = Tab.Networks).graph
    }
    LaunchedEffect(currentTab) {
        if (currentTab != null) model.lastTab = currentTab.graph
    }

    // Nothing is asked at the start: the checkup says why on its own screen, and the Wi‑Fi tab here, once.
    var explains by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(currentTab) {
        if (currentTab == Tab.Networks && !model.demo && !model.wifiAccessExplained && Permissions.missing(context).isNotEmpty()) explains = true
    }
    if (explains) {
        WifiAccessDialog { goesOn ->
            explains = false
            model.wifiAccessExplained = true
            if (goesOn) requestPermissions(false)
        }
    }

    CheckupKeepsScreenOn(model)
    OpenFromReminder(model, navigator, ready = currentTab != null)
    OpenFromSensorNotice(model, navigator, ready = currentTab != null)

    // The Bluetooth tab listens only while it is showing, its device cards included.
    val onBluetooth = currentTab == Tab.Bluetooth
    LaunchedEffect(onBluetooth) {
        if (onBluetooth) model.ble.resumeUnlessPaused() else model.ble.leave()
    }

    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val notify: (String) -> Unit = remember {
        { message ->
            scope.launch {
                snackbar.currentSnackbarData?.dismiss()
                snackbar.showSnackbar(message)
            }
        }
    }

    ProvideScreenServices(notify = notify, bottomBar = true, requestPermissions = { requestPermissions(currentTab != Tab.Checkup) }) {
        Scaffold(
            containerColor = MaterialTheme.colorScheme.background,
            contentWindowInsets = WindowInsets(0),
            snackbarHost = { SnackbarHost(snackbar) },
            bottomBar = {
                NavigationBar(containerColor = MaterialTheme.colorScheme.surfaceContainerLow, tonalElevation = 0.dp) {
                    // One scale for every label, so they stay the same size when the narrow cover screen shrinks them.
                    val labelScale = remember(LocalConfiguration.current.screenWidthDp) { mutableFloatStateOf(1f) }
                    Tab.entries.forEach { tab ->
                        val selected = currentTab == tab
                        NavigationBarItem(
                            selected = selected,
                            onClick = { openTab(nav, tab) },
                            icon = { Icon(if (selected) tab.selected else tab.idle, contentDescription = null) },
                            label = { TabLabel(tab.label(), labelScale) },
                            colors = NavigationBarItemDefaults.colors(
                                indicatorColor = MaterialTheme.colorScheme.primaryContainer,
                                selectedIconColor = MaterialTheme.colorScheme.onPrimaryContainer,
                                selectedTextColor = MaterialTheme.colorScheme.onSurface,
                            ),
                        )
                    }
                }
            },
        ) { padding ->
            NavHost(
                nav,
                startDestination = start,
                modifier = Modifier.padding(bottom = padding.calculateBottomPadding()).consumeWindowInsets(PaddingValues(bottom = padding.calculateBottomPadding())),
                enterTransition = { enter() },
                exitTransition = { exit() },
                popEnterTransition = { popEnter() },
                popExitTransition = { popExit() },
            ) {
                navigation(startDestination = Tab.Networks.start, route = Tab.Networks.graph) {
                    composable(Tab.Networks.start) { NetworksScreen(model, navigator) }
                    composable("${Tab.Networks.cardRoute}/{id}") { summaryCard(model, navigator, it) }
                    composable("network/{id}") { NetworkDetail(model, navigator, it.mac("id"), entryId = null) }
                    composable("client/{mac}") { ClientDetail(model, navigator, it.mac("mac"), entryId = null) }
                    historyScreens(model, navigator, Tab.Networks)
                    composable("saved/network/{entry}/{id}") { NetworkDetail(model, navigator, it.mac("id"), it.text("entry")) }
                    composable("saved/client/{entry}/{mac}") { ClientDetail(model, navigator, it.mac("mac"), it.text("entry")) }
                    composable("channels") { ChannelsScreen(model, navigator) }
                    composable("saved-networks") { SavedNetworksScreen(model, navigator) }
                    composable("pcap") {
                        PcapScreen(navigator::back, onAsk = assistantAsk(model, navigator))
                    }
                    composable("sensor") {
                        SensorScreen(model, onBack = navigator::back, onFlash = { nav.navigate("flash") }, onLicenses = navigator::licenses, onAppLock = navigator::appLock, onTrap = navigator::trap, onTrapSetup = navigator::trapSetup)
                    }
                    composable("trap/{id}") { TrapScreen(model, navigator, it.text("id")) }
                    composable("trap/{id}/setup") { TrapSetupScreen(model, navigator, it.text("id")) }
                    composable("trap/{id}/guest/{visitor}") { TrapGuestScreen(model, navigator, it.text("id"), it.text("visitor")) }
                    composable("trap/{id}/ntfy") { TrapNtfyScreen(model, navigator, it.text("id")) }
                    composable("trap/{id}/bait/{bait}") { TrapBaitScreen(model, navigator, it.text("id"), it.text("bait")) }
                    composable("flash") { FlashScreen(model) { nav.popBackStack() } }
                    composable("capture-pcap/{name}") {
                        val label = it.text("name")
                        val capture = remember { "$label.pcap" to model.link.rawCapturePcap() }
                        PcapScreen(navigator::back, capture, onSave = { sharePcap(context, capture.second, label) }, onAsk = assistantAsk(model, navigator))
                    }
                }
                navigation(startDestination = Tab.Lan.start, route = Tab.Lan.graph) {
                    composable(Tab.Lan.start) { LanScreen(model, navigator) }
                    composable("${Tab.Lan.cardRoute}/{id}") { summaryCard(model, navigator, it) }
                    composable("web-links") { WebLinksScreen(model, navigator) }
                    composable("host/{ip}") { LanDetail(model, navigator, it.text("ip"), entryId = null) }
                    historyScreens(model, navigator, Tab.Lan)
                    composable("saved/host/{entry}/{ip}") { LanDetail(model, navigator, it.text("ip"), it.text("entry")) }
                }
                navigation(startDestination = Tab.Internet.start, route = Tab.Internet.graph) {
                    composable(Tab.Internet.start) { InternetScreen(model, navigator) }
                    composable("${Tab.Internet.cardRoute}/{id}") { summaryCard(model, navigator, it) }
                    historyScreens(model, navigator, Tab.Internet)
                    composable("saved/connection/{entry}/{at}") {
                        SavedLinkScreen(model, navigator, it.text("entry"), it.arguments?.getString("at")?.toLongOrNull() ?: 0L)
                    }
                    composable("connection") { LinkScreen(model, navigator) }
                    composable("link-check") { LinkCheckScreen(model, navigator) }
                    composable("speed-test") { SpeedTestScreen(model, navigator) }
                    composable("trace-route") { TraceScreen(model, navigator) }
                    composable("traffic") { SnifferScreen(model, navigator) }
                    composable("traffic/list") { TrafficListScreen(model, navigator, sessionId = null) }
                    composable("traffic/text") { BodyTextScreen(model, navigator) }
                    composable("traffic/value/{number}") {
                        DecodedValueScreen(model, navigator, it.arguments?.getString("number")?.toIntOrNull() ?: -1)
                    }
                    composable("traffic/decode") { DecodeTextScreen(model, navigator) }
                    composable("traffic/sessions") { SavedTrafficScreen(model, navigator) }
                    composable("traffic/saved/{id}") { TrafficListScreen(model, navigator, sessionId = it.text("id")) }
                    composable("traffic/endpoint/{key}") { TrafficEndpointScreen(model, navigator, it.text("key"), sessionId = null) }
                    composable("traffic/saved/{id}/endpoint/{key}") {
                        TrafficEndpointScreen(model, navigator, it.text("key"), sessionId = it.text("id"))
                    }
                    composable("traffic/hosts") { TrafficHostsScreen(model, navigator) }
                    composable("traffic/repeat") { TrafficRepeatScreen(model, navigator) }
                    composable("traffic/throttle") { TrafficThrottleScreen(model, navigator) }
                    composable("traffic/map") { TrafficMapLocalScreen(model, navigator) }
                    composable("traffic/map/new") { TrafficMapRuleScreen(model, navigator, ruleId = null) }
                    composable("traffic/map/rule/{id}") { TrafficMapRuleScreen(model, navigator, ruleId = it.text("id")) }
                    composable("traffic/flow/{id}/e/{exchange}/ws/{number}") {
                        TrafficMessageScreen(
                            model, navigator,
                            it.arguments?.getString("id")?.toLongOrNull() ?: -1L,
                            it.arguments?.getString("exchange")?.toIntOrNull() ?: 0,
                            it.arguments?.getString("number")?.toIntOrNull() ?: 0,
                            sessionId = null,
                        )
                    }
                    composable("traffic/saved/{id}/flow/{flow}/e/{exchange}/ws/{number}") {
                        TrafficMessageScreen(
                            model, navigator,
                            it.arguments?.getString("flow")?.toLongOrNull() ?: -1L,
                            it.arguments?.getString("exchange")?.toIntOrNull() ?: 0,
                            it.arguments?.getString("number")?.toIntOrNull() ?: 0,
                            sessionId = it.text("id"),
                        )
                    }
                    composable("traffic/flow/{id}/e/{exchange}/body/{side}") {
                        TrafficBodyScreen(
                            model, navigator,
                            it.arguments?.getString("id")?.toLongOrNull() ?: -1L,
                            it.arguments?.getString("exchange")?.toIntOrNull() ?: 0,
                            sessionId = null,
                            request = it.arguments?.getString("side") == "req",
                        )
                    }
                    composable("traffic/saved/{id}/flow/{flow}/e/{exchange}/body/{side}") {
                        TrafficBodyScreen(
                            model, navigator,
                            it.arguments?.getString("flow")?.toLongOrNull() ?: -1L,
                            it.arguments?.getString("exchange")?.toIntOrNull() ?: 0,
                            sessionId = it.text("id"),
                            request = it.arguments?.getString("side") == "req",
                        )
                    }
                    composable("traffic/flow/{id}/e/{exchange}") {
                        TrafficFlowScreen(
                            model, navigator,
                            it.arguments?.getString("id")?.toLongOrNull() ?: -1L,
                            sessionId = null,
                            exchange = it.arguments?.getString("exchange")?.toIntOrNull(),
                        )
                    }
                    composable("traffic/saved/{id}/flow/{flow}/e/{exchange}") {
                        TrafficFlowScreen(
                            model, navigator,
                            it.arguments?.getString("flow")?.toLongOrNull() ?: -1L,
                            sessionId = it.text("id"),
                            exchange = it.arguments?.getString("exchange")?.toIntOrNull(),
                        )
                    }
                    composable("traffic/flow/{id}") {
                        TrafficFlowScreen(model, navigator, it.arguments?.getString("id")?.toLongOrNull() ?: -1L, sessionId = null)
                    }
                    composable("traffic/saved/{id}/flow/{flow}") {
                        TrafficFlowScreen(
                            model,
                            navigator,
                            it.arguments?.getString("flow")?.toLongOrNull() ?: -1L,
                            sessionId = it.text("id"),
                        )
                    }
                }
                navigation(startDestination = Tab.Bluetooth.start, route = Tab.Bluetooth.graph) {
                    composable(Tab.Bluetooth.start) { BluetoothScreen(model, navigator) }
                    composable("${Tab.Bluetooth.cardRoute}/{id}") { summaryCard(model, navigator, it) }
                    composable("ble/{address}") { BleDetail(model, navigator, it.text("address"), entryId = null) }
                    historyScreens(model, navigator, Tab.Bluetooth)
                    composable("saved/ble/{entry}/{address}") { BleDetail(model, navigator, it.text("address"), it.text("entry")) }
                }
                navigation(startDestination = Tab.Checkup.start, route = Tab.Checkup.graph) {
                    composable(Tab.Checkup.start) { cattivole.spectra.assistant.ui.AssistantHomeScreen(model, navigator) }
                    composable("${Tab.Checkup.cardRoute}/{id}") { summaryCard(model, navigator, it) }
                    composable(Tab.Checkup.lockRoute) { AppLockScreen(model, navigator::back) }
                    composable("assistant/models") { cattivole.spectra.assistant.ui.AssistantModelsScreen(model, navigator) }
                    composable("assistant/searches") { cattivole.spectra.assistant.ui.AssistantSearchesScreen(model, navigator) }
                    composable("assistant/searches/{id}") {
                        cattivole.spectra.assistant.ui.AssistantSearchScreen(model, navigator, it.arguments?.getString("id").orEmpty())
                    }
                    composable("assistant/reminders") { CheckupRemindersScreen(model, navigator) }
                    composable(CHECKUP) { CheckupResultScreen(model, navigator) }
                    composable("assistant/checkup/before") { CheckupPreparationScreen(model, navigator) }
                    composable("assistant/checkup/devices/{id}/{rule}") { CheckupDevicesScreen(model, navigator, it.text("id"), it.text("rule")) }
                    composable(PAST_CHECKUPS) { CheckupHistoryScreen(model, navigator) }
                    composable(STAY) { StayScreen(model, navigator) }
                    composable("$STAY/before/{new}") { StayPreparationScreen(model, navigator, it.text("new") == "true") }
                    composable("$PAST_CHECKUPS/{id}") { CheckupResultScreen(model, navigator, it.text("id")) }
                    composable("assistant/internet") { cattivole.spectra.assistant.ui.AssistantInternetScreen(model, navigator) }
                }
            }
        }
    }
}

/**
 * Follows a tap on the reminder once the screen is [ready] and the user is at it: after the app's lock is opened, and
 * after a sheet or a dialog that is open is closed, since it may hold something not saved. Each of them is a window of
 * its own and takes the focus of this one.
 */
@Composable
private fun OpenFromReminder(model: SpectraModel, navigator: Navigator, ready: Boolean) {
    model.generation
    val tapped by model.reminderTap.waiting.collectAsState()
    val lock by model.lock.state.collectAsState()
    val inFront = LocalWindowInfo.current.isWindowFocused
    LaunchedEffect(tapped, ready, inFront, lock.locked, model.checkups.loaded) {
        val locked = model.lock.state.value.locked && !model.demo
        if (!ready || !inFront || locked || !model.checkups.loaded || !model.reminderTap.take()) return@LaunchedEffect
        navigator.checkupFromReminder(model.checkupUnderway, hasCheckup = model.checkups.latest != null)
    }
}

/** Follows a tap on a notice about a trap, as [OpenFromReminder] does. */
@Composable
private fun OpenFromSensorNotice(model: SpectraModel, navigator: Navigator, ready: Boolean) {
    val tapped by model.sensorTap.waiting.collectAsState()
    val lock by model.lock.state.collectAsState()
    val inFront = LocalWindowInfo.current.isWindowFocused
    LaunchedEffect(tapped, ready, inFront, lock.locked) {
        val locked = model.lock.state.value.locked && !model.demo
        if (!ready || !inFront || locked || !model.sensorTap.take()) return@LaunchedEffect
        navigator.sensorFromNotice()
    }
}

/**
 * A tab's name on one line. A name too wide for its slot shrinks the shared [scale] a step at a time,
 * down to [MIN_LABEL_SCALE] of the usual size, however large the system text is; past that it ends in an ellipsis. It is drawn only once it fits.
 */
@Composable
private fun TabLabel(text: String, scale: MutableFloatState) {
    val style = LocalTextStyle.current
    val least = MIN_LABEL_SCALE / LocalDensity.current.fontScale.coerceAtLeast(1f)
    var fits by remember(text) { mutableStateOf(false) }
    Text(
        text,
        maxLines = 1,
        softWrap = false,
        overflow = TextOverflow.Ellipsis,
        style = style.copy(fontSize = style.fontSize * scale.floatValue),
        modifier = Modifier.drawWithContent { if (fits) drawContent() },
        onTextLayout = { layout ->
            val over = layout.hasVisualOverflow
            if (over && scale.floatValue > least) {
                scale.floatValue = (scale.floatValue - 0.05f).coerceAtLeast(least)
            } else {
                fits = true
            }
        },
    )
}

private const val MIN_LABEL_SCALE = 0.75f

/** The decode screen's ✨: the capture is kept for the assistant, then a summary card about it opens. */
private fun assistantAsk(model: SpectraModel, navigator: Navigator): ((String, cattivole.spectra.core.CaptureAnalysis, Boolean) -> Unit)? =
    if (!cattivole.spectra.assistant.AssistantModel.isSupported) null else { name, analysis, fromSensor ->
        model.captures.keep(name, analysis, fromSensor)
        navigator.summary(model, cattivole.spectra.assistant.CardSubject.Capture)
    }

/** A tab's own history: the list of its sessions and one session, inside that tab's graph. */
private fun androidx.navigation.NavGraphBuilder.historyScreens(model: SpectraModel, navigator: Navigator, tab: Tab) {
    val area = tab.area ?: return
    composable(tab.historyRoute) { HistoryScreen(model, navigator, area) }
    composable("${tab.historyRoute}/{id}") { HistoryDetail(model, navigator, it.text("id"), area) }
    composable(tab.licensesRoute) { LicensesScreen(navigator) }
    composable(tab.lockRoute) { AppLockScreen(model, navigator::back) }
    composable("${tab.licensesRoute}/{index}") { LicenseDetail(navigator, it.arguments?.getString("index")?.toIntOrNull() ?: -1) }
}

@Composable
private fun summaryCard(model: SpectraModel, navigator: Navigator, entry: NavBackStackEntry) {
    val id = runCatching { java.util.UUID.fromString(entry.text("id")) }.getOrNull() ?: return
    cattivole.spectra.assistant.ui.AssistantCardScreen(model, navigator, id)
}

private fun NavBackStackEntry.text(key: String): String = Uri.decode(arguments?.getString(key).orEmpty())
private fun NavBackStackEntry.mac(key: String): MacAddress? = MacAddress.parse(text(key).replace('-', ':'))

internal fun MacAddress.routeId(): String = text.replace(':', '-')

/** What the Wi‑Fi tab needs the accesses for, before Android asks about them: its own question does not say. */
@Composable
private fun WifiAccessDialog(onAnswer: (goesOn: Boolean) -> Unit) {
    AlertDialog(
        onDismissRequest = { onAnswer(false) },
        title = { Text(tr("Access to Wi‑Fi around you")) },
        text = { Text(tr("Android shows apps the networks around, and the name of yours, only with precise location. “Nearby devices” is for the sensor and Bluetooth. The phone will ask about both.")) },
        confirmButton = { TextButton(onClick = { onAnswer(true) }) { Text(tr("Continue")) } },
        dismissButton = { TextButton(onClick = { onAnswer(false) }) { Text(tr("Not now")) } },
    )
}

private fun openTab(nav: NavHostController, tab: Tab) {
    fun isOnTab() = nav.currentBackStackEntry?.destination?.hierarchy?.any { it.route == tab.graph } == true
    if (isOnTab()) {
        // Tapping the open tab goes back to its first screen. A screen opened from another tab has none under it.
        if (!nav.popBackStack(tab.start, inclusive = false)) {
            nav.navigate(tab.start) { popUpTo(nav.graph.findStartDestination().id) { saveState = true } }
        }
        return
    }
    nav.navigate(tab.graph) {
        popUpTo(nav.graph.findStartDestination().id) { saveState = true }
        launchSingleTop = true
        restoreState = true
    }
    // It comes back as it was left, but not on a screen of another tab that was opened from it.
    while (!isOnTab() && nav.popBackStack()) Unit
}

/** The bar from left to right. */
internal val tabOrder: List<String> get() = Tab.entries.map { it.graph }

/** The tab saved under [route], if there still is one. */
internal fun tabOf(route: String?): String? = tabOrder.firstOrNull { it == route }

private val tabStarts = Tab.entries.map { it.start }.toSet()

private fun AnimatedContentTransitionScope<NavBackStackEntry>.isTabSwitch(): Boolean =
    initialState.destination.route in tabStarts && targetState.destination.route in tabStarts

private fun AnimatedContentTransitionScope<NavBackStackEntry>.enter(): EnterTransition =
    if (isTabSwitch()) fadeIn(tween(180)) else slideInHorizontally(tween(280)) { it / 3 } + fadeIn(tween(220))

private fun AnimatedContentTransitionScope<NavBackStackEntry>.exit(): ExitTransition =
    if (isTabSwitch()) fadeOut(tween(120)) else slideOutHorizontally(tween(280)) { -it / 8 } + fadeOut(tween(200))

private fun AnimatedContentTransitionScope<NavBackStackEntry>.popEnter(): EnterTransition =
    if (isTabSwitch()) fadeIn(tween(180)) else slideInHorizontally(tween(280)) { -it / 8 } + fadeIn(tween(220))

private fun AnimatedContentTransitionScope<NavBackStackEntry>.popExit(): ExitTransition =
    if (isTabSwitch()) fadeOut(tween(120)) else slideOutHorizontally(tween(280)) { it / 3 } + fadeOut(tween(200))
