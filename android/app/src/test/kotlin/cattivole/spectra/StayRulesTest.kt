package cattivole.spectra

import cattivole.spectra.core.BeaconDecode
import cattivole.spectra.core.BleAdvertisement
import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.BleFields
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.NotableDevice
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.ServiceAdvertisement
import cattivole.spectra.core.StayBlock
import cattivole.spectra.core.StayFacts
import cattivole.spectra.core.StayFinding
import cattivole.spectra.core.StayHost
import cattivole.spectra.core.StayNetwork
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRecord
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.StaySender
import cattivole.spectra.core.StaySign
import cattivole.spectra.core.StayTag
import cattivole.spectra.core.StayVerdict
import cattivole.spectra.core.StayWeight
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.TrackerDetector
import cattivole.spectra.core.UPnPIdentity
import cattivole.spectra.core.artApartFromCamera
import cattivole.spectra.core.code
import cattivole.spectra.core.hasWordOf
import cattivole.spectra.platform.tags
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The signs, the weights, their order and the verdict of a hotel check. Mirrors the iOS `StayRulesTests`. */
class StayRulesTest {
    private val cameraType = "urn:schemas-upnp-org:device:DigitalSecurityCamera:1"
    private val tile = TrackerAssessment.Kind.TILE

    private fun host(last: Int, kind: DeviceArt = DeviceArt.UNKNOWN, rtsp: Boolean = false) =
        StayHost("192.0.2.$last", kind = kind, hasRtsp = rtsp)

    private fun only(host: StayHost): StayFinding? = StayRules.findings(StayFacts(listOf(host))).also { assertTrue(it.size <= 1) }.firstOrNull()

    private fun record(
        findings: List<StayFinding> = emptyList(), missed: Map<StayBlock, StayReason> = emptyMap(), swept: Int = 254, total: Int = 254,
    ) = StayRecord(
        "1", 1, 2, 1, StayNetwork("Guest Example", "192.0.2.0/24"),
        StayBlock.entries.associate { it.code to (missed[it]?.missed ?: CheckupBlockState.done) }, swept, total, 3, findings,
    )

    private fun finding(id: Int, weight: StayWeight, explained: Boolean = false) =
        StayFinding("$id", listOf("rtsp"), weight.code, explained = explained)

    // Row by row

    @Test
    fun row1_aThingThatAlsoAnswersAsACameraIsWorthChecking() {
        val others = listOf(
            DeviceArt.TV, DeviceArt.BOX, DeviceArt.CONSOLE, DeviceArt.PHONE, DeviceArt.TABLET, DeviceArt.LAPTOP,
            DeviceArt.DESKTOP, DeviceArt.STORAGE, DeviceArt.ROUTER,
        )
        for (kind in others) {
            val answers = only(host(20, kind, rtsp = true))!!
            assertEquals(kind.name, "check", answers.weight)
            assertEquals(kind, StayRules.otherKind(answers))
            assertEquals(kind.name, "check", only(host(20, kind).copy(upnpType = cameraType))!!.weight)
        }
    }

    @Test
    fun row1_televisionWithRtsp() {
        val tv = LanDevice(
            "192.0.2.30", hostnames = listOf("Living Room TV"),
            profile = LanProfile(rtsp = listOf(RtspService(554, null, "OPTIONS"))),
        )
        assertEquals(DeviceArt.TV, tv.artApartFromCamera)
        val found = only(StayHost.of(tv, answered = true))!!
        assertEquals("check", found.weight)
        assertEquals("tv", found.kind)
        assertEquals(listOf("rtsp"), found.signs)
    }

    private fun withRtsp(name: String) = LanDevice(
        "192.0.2.31", hostnames = listOf(name), profile = LanProfile(rtsp = listOf(RtspService(554, null, "OPTIONS"))),
    )

    /** "CCTV" is no television, and what is called so is not taken for another thing. */
    @Test
    fun row1_aCamerasNameDoesNotSayWhatElseItIs() {
        for (name in listOf("CCTV", "CCTV-Room3", "TVT camera", "CCTV1", "camera2", "nvr8", "Intelbras TV", "Reolink TV")) {
            val device = withRtsp(name)
            assertEquals(name, DeviceArt.UNKNOWN, device.artApartFromCamera)
            val found = only(StayHost.of(device, answered = true))!!
            assertEquals(name, listOf("rtsp", "cameraName") to "look", found.signs to found.weight)
            assertEquals(name, "camera", found.kind)
        }
        // By the name the device gives itself over UPnP, too.
        val described = LanDevice("192.0.2.31", profile = LanProfile(upnp = UPnPIdentity(friendlyName = "CCTV", deviceType = cameraType)))
        assertEquals("look", only(StayHost.of(described, answered = true))!!.weight)
    }

    /** What is known of a gadget without its camera's answer stays known. */
    @Test
    fun aGadgetStaysAGadgetWithoutItsCamera() {
        val gadget = LanDevice("192.0.2.32", profile = LanProfile(upnp = UPnPIdentity(deviceType = "urn:schemas-upnp-org:device:BinaryLight:1")))
        assertEquals(DeviceArt.HUB, gadget.artApartFromCamera)
        gadget.profile = gadget.profile.copy(rtsp = listOf(RtspService(554, null, "OPTIONS")))
        assertEquals(NotableDevice.CAMERA, gadget.notable)
        assertEquals(DeviceArt.HUB, gadget.artApartFromCamera)
        assertEquals("look", only(StayHost.of(gadget, answered = true))!!.weight)
    }

    @Test
    fun row2_whatAnswersAsACameraIsToBeLookedAtNow() {
        val answers = only(host(20, rtsp = true))!!
        assertEquals("look", answers.weight)
        assertEquals("camera", answers.kind)
        assertNull(StayRules.otherKind(answers))
        for (type in listOf(cameraType, "urn:example:device:VideoSurveillance:1", "urn:example:device:Doorbell:1")) {
            assertEquals(listOf("upnpCamera"), only(host(20).copy(upnpType = type))!!.signs)
            assertEquals("look", only(host(20).copy(upnpType = type))!!.weight)
        }
    }

    @Test
    fun row3_aNameOrAMakerIsWorthChecking() {
        val named = only(host(20).copy(words = listOf("IPCAM Example")))!!
        assertEquals(listOf("cameraName") to "check", named.signs to named.weight)
        val made = only(host(20).copy(maker = "Ring"))!!
        assertEquals(listOf("cameraMaker") to "check", made.signs to made.weight)
        // A name is not an answer: a television is not called into question by it, and stays in the same row.
        assertNull(StayRules.otherKind(only(host(20, DeviceArt.TV).copy(words = listOf("TV camera")))!!))
    }

    @Test
    fun row4_aTagWithoutItsOwnerNearby() {
        assertEquals("check", tag(true, -72).weight)
        assertEquals("note", tag(true, -73).weight)
    }

    @Test
    fun row5_theRestIsGoodToKnow() {
        assertEquals("note", tag(null, -40).weight)
        assertEquals(listOf("trackerNearby"), tag(null, -40).signs)
    }

    private fun tag(separated: Boolean?, rssi: Int) = StayRules.findings(StayFacts(tags = listOf(StayTag(tile, separated, rssi)))).single()

    /** AC-19: until it has been tried on real cameras, a steady sender is only good to know, however close. */
    @Test
    fun streamIsANoteUntilCalibrated() {
        assertEquals(StayWeight.NOTE, StayRules.streamWeight)
        val found = StayRules.findings(StayFacts(senders = listOf(StaySender("Ring", -30, 90_000)))).single()
        assertEquals("note", found.weight)
        // Even of a maker of cameras: the sensor hears the neighbours too.
        assertEquals(listOf("stream"), found.signs)
        assertEquals("Ring", found.maker)
        assertEquals(90_000L, found.rate)
        assertEquals(-30, found.rssi)
        assertNull(found.ip)
        assertNull(found.kind)
    }

    // Signs

    @Test
    fun oneFindingHasAllItsSigns() {
        val all = only(host(20, rtsp = true).copy(upnpType = cameraType, words = listOf("Front camera"), maker = "Hikvision"))!!
        assertEquals(listOf("rtsp", "upnpCamera", "cameraName", "cameraMaker"), all.signs)
        assertEquals("look", all.weight)
    }

    @Test
    fun theRouterOnlyByItsAnswersAndThePhoneNever() {
        val router = host(1, DeviceArt.ROUTER).copy(isRouter = true, words = listOf("camera"), maker = "Hikvision")
        assertNull(only(router))
        assertEquals(listOf("rtsp") to "check", only(router.copy(hasRtsp = true))!!.let { it.signs to it.weight })
        assertNull(only(host(5, rtsp = true).copy(isPhone = true, words = listOf("camera"))))
    }

    @Test
    fun anOpenPortAloneIsNoSign() {
        val device = LanDevice("192.0.2.9", openPorts = listOf(cattivole.spectra.core.DiscoveredPort(554, "RTSP")))
        assertNull(only(StayHost.of(device, answered = true)))
    }

    @Test
    fun wordsAreTakenFromEverythingADeviceSaysOfItself() {
        val base = { profile: LanProfile -> StayHost.of(LanDevice("192.0.2.9", profile = profile), answered = true) }
        val banner = HttpBanner(80, false, 200, null, null, title = null, realm = null)
        val camera = listOf(
            base(LanProfile(upnp = UPnPIdentity(friendlyName = "Hall Webcam"))),
            base(LanProfile(upnp = UPnPIdentity(model = "NVR-4"))),
            base(LanProfile(upnp = UPnPIdentity(manufacturer = "Hikvision"))),
            base(LanProfile(banners = listOf(banner.copy(title = "NetCam login")))),
            base(LanProfile(banners = listOf(banner.copy(realm = "DVR")))),
            StayHost.of(LanDevice("192.0.2.9", hostnames = listOf("ipcam-1.local")), answered = true),
        )
        for (host in camera) assertEquals("$host", listOf(StaySign.CAMERA_NAME), StayRules.signs(host))
        assertEquals(emptyList<StaySign>(), StayRules.signs(base(LanProfile(banners = listOf(banner.copy(title = "Scamera shop"))))))
    }

    /** The device's own name comes first. Of its page only what is the sign itself is one, and its maker never is. */
    @Test
    fun theNameOfAFinding() {
        fun name(title: String?, realm: String? = null, names: List<String> = emptyList(), upnp: UPnPIdentity? = null, isRouter: Boolean = false): String? {
            val page = HttpBanner(80, false, 200, null, null, title = title, realm = realm)
            val device = LanDevice(
                "192.0.2.9", macAddress = MacAddress.parse("00:03:93:00:00:01"), hostnames = names, isGateway = isRouter,
                profile = LanProfile(upnp = upnp, banners = listOf(page)),
            )
            assertTrue(device.manufacturer != null)
            return StayHost.of(device, answered = true).name
        }
        assertEquals("NetCam login", name("NetCam login"))
        assertEquals("DVR", name("Login", realm = "DVR"))
        assertEquals("hall", name("NetCam login", names = listOf("hall")))
        assertEquals("Hall", name("NetCam login", upnp = UPnPIdentity(friendlyName = "Hall")))
        assertNull(name("Login", realm = "Private"))
        assertNull(name("NetCam login", isRouter = true))
    }

    /** A camera's word in one field of an announcement takes away that field alone: the rest still says what the device is. */
    @Test
    fun aCamerasWordInAnAnnouncementTakesAwayOnlyItsField() {
        fun kind(name: String, model: String?, type: String) =
            LanDevice("192.0.2.33", services = listOf(ServiceAdvertisement(name = name, type = type, model = model))).artApartFromCamera
        val byType = kind("Hall", null, "_device-info._tcp")
        val byModel = kind("Hall", "iPad13,4", "_http._tcp")
        assertTrue("$byType $byModel", DeviceArt.UNKNOWN !in listOf(byType, byModel) && byType != byModel)
        // The word is in the name, then in the model.
        assertEquals(byType, kind("CCTV", null, "_device-info._tcp"))
        assertEquals(byModel, kind("CCTV", "iPad13,4", "_http._tcp"))
        assertEquals(byType, kind("Hall", "IPCAM Example", "_device-info._tcp"))
    }

    /** Whatever the sign was, a thing of no known kind is shown as a camera. */
    @Test
    fun theKindOfAnUnknownDevice() {
        for (host in listOf(host(20, rtsp = true), host(20).copy(words = listOf("webcam")), host(20).copy(maker = "Ring"))) {
            assertEquals("camera", only(host)!!.kind)
        }
        assertEquals("tv", only(host(20, DeviceArt.TV).copy(maker = "Ring"))!!.kind)
    }

    /** Digits may follow a camera's word; a digit before it or a letter on either side makes it another word. */
    @Test
    fun aCamerasWordMayBeNumbered() {
        for (text in listOf("CCTV1", "camera2", "nvr8", "Hall-IPCAM12_a", "doorbell 3", "IPCamera", "ipcamera4", "Intelbras")) assertTrue(text, StayRules.saysCamera(text))
        for (text in listOf("2camera", "1CCTV1", "cameras2", "xnvr8", "camera2x", "Scamera1")) assertFalse(text, StayRules.saysCamera(text))
        // A maker's name is still a whole word.
        assertTrue(StayRules.saysCamera("Ring"))
        assertFalse(StayRules.saysCamera("ring2"))
        assertFalse(StayRules.saysCamera("axis communications1"))
        assertFalse(NotableDevice.isCameraMaker("Hikvision2"))
    }

    /** AC-16. */
    @Test
    fun makersAreComparedByWholeWords() {
        assertFalse(NotableDevice.isCameraMaker("Murata Manufacturing"))
        assertTrue(NotableDevice.isCameraMaker("Ring"))
        assertTrue(NotableDevice.isCameraMaker("RING LLC"))
        assertNull(NotableDevice.classify("Murata Manufacturing", null, null, hasRtsp = false))
        assertEquals(NotableDevice.CAMERA, NotableDevice.classify("Ring", null, null, hasRtsp = false))
        assertTrue("My-Camera_2".hasWordOf(listOf("camera")))
        assertTrue("webcam wire ring".hasWordOf(listOf("ring")))
        assertFalse("cameras".hasWordOf(listOf("camera")))
        assertFalse("camera2".hasWordOf(listOf("camera")))
        // The first match may be a part of a word, and a later one the word itself.
        assertTrue("spring ring".hasWordOf(listOf("ring")))
    }

    // Tags

    /** AC-16. */
    @Test
    fun googleTagsAreHeardInTheirOwnFrames() {
        fun heard(type: Int, size: Int = 21): BleDevice {
            val data = ByteArray(size).also { it[0] = type.toByte() }
            val packet = BleFields(serviceData = mapOf("0000feaa-0000-1000-8000-00805f9b34fb" to data))
            return BleDevice("C4:00:00:00:00:01", "Random static", -60, 0).also { it.absorb(BleAdvertisement.parse(packet), null, -60, 0) }
        }
        val google = TrackerAssessment.Kind.FIND_MY_DEVICE
        assertEquals(google to null, TrackerDetector.assess(heard(0x40), 0)!!.let { it.kind to it.separated })
        assertEquals(google to true, TrackerDetector.assess(heard(0x41), 0)!!.let { it.kind to it.separated })
        for (beacon in listOf(0x00, 0x10, 0x20, 0x30)) assertNull("$beacon", TrackerDetector.assess(heard(beacon), 0))
        assertNull(TrackerDetector.assess(heard(0x40, size = 20), 0))
        assertEquals("Find My Device network", BeaconDecode.decode("FEAA", ByteArray(21).also { it[0] = 0x41 })?.title)
        assertEquals("Eddystone-EID", BeaconDecode.decode("FEAA", ByteArray(21).also { it[0] = 0x30 })?.title)
    }

    /** AC-11: in a room everything stays near for hours, so the minutes a tag has been there say nothing. */
    @Test
    fun aTagIsNotWorseForStayingNearby() {
        fun found(minutes: Int): List<StayFinding> {
            val advertisement = BleAdvertisement.parse(BleFields(serviceData = mapOf("0000feed-0000-1000-8000-00805f9b34fb" to byteArrayOf(2))))
            val device = BleDevice("C4:00:00:00:00:02", "Random static", -60, 0)
            for (minute in 0..minutes) device.absorb(advertisement, null, -60, minute * 60_000L)
            val now = minutes * 60_000L
            val assessment = TrackerDetector.assess(device, now)!!
            if (minutes >= 10) assertEquals(TrackerAssessment.Level.ALERT, assessment.level)
            return StayRules.findings(StayFacts(tags = listOf(StayTag(assessment.kind, assessment.separated, device.rssi))))
        }
        assertEquals("note", found(0).single().weight)
        assertEquals(found(0), found(11))
    }

    @Test
    fun tagsOfAKindAreOneFinding() {
        val found = StayRules.findings(
            StayFacts(
                tags = listOf(
                    StayTag(tile, null, -80), StayTag(tile, null, -55),
                    StayTag(TrackerAssessment.Kind.FIND_MY, true, -80), StayTag(TrackerAssessment.Kind.FIND_MY, true, -70),
                    StayTag(TrackerAssessment.Kind.FIND_MY, null, -40), StayTag(TrackerAssessment.Kind.CHIPOLO, false, -40),
                ),
            ),
        )
        assertEquals(listOf(TrackerAssessment.Kind.FIND_MY.code, tile.code), found.map { it.value })
        // Those without their owner speak for the kind, and only they are counted.
        assertEquals(listOf("trackerLost"), found[0].signs)
        assertEquals(listOf("tag", "tag"), found.map { it.kind })
        assertEquals(listOf<Any?>("check", -70, 2), found[0].let { listOf(it.weight, it.rssi, it.count) })
        assertEquals(listOf<Any?>("note", -55, 2), found[1].let { listOf(it.weight, it.rssi, it.count) })
    }

    /** The strongest signal since the check began, not the last one and not one from the way here. */
    @Test
    fun theSignalOfATagIsItsStrongest() {
        val packet = BleAdvertisement.parse(BleFields(serviceData = mapOf("0000feed-0000-1000-8000-00805f9b34fb" to byteArrayOf(2))))
        val device = BleDevice("C4:00:00:00:00:02", "Random static", -30, 0)
        for ((at, rssi) in listOf(0L to -30, 1000L to -80, 2000L to -55, 3000L to -85)) device.absorb(packet, null, rssi, at)
        assertEquals(mapOf(device.address to StayTag(tile, null, -55)), tags(listOf(device), start = 500, now = 3000))
        assertTrue(tags(listOf(device), start = 3500, now = 4000).isEmpty())
    }

    // Order

    @Test
    fun orderIsWeightRowSignalNameAddress() {
        val facts = StayFacts(
            hosts = listOf(
                host(100, rtsp = true), host(20, rtsp = true), host(21, rtsp = true).copy(name = "B"),
                host(22, rtsp = true).copy(name = "A"), host(40).copy(maker = "Ring"), host(41, DeviceArt.TV, rtsp = true),
            ),
            senders = listOf(StaySender(null, -80, 9000), StaySender(null, -50, 9000)),
            tags = listOf(StayTag(TrackerAssessment.Kind.FIND_MY, true, -60), StayTag(tile, null, -65)),
        )
        val expected = listOf(
            "192.0.2.22", "192.0.2.21", "192.0.2.20", "192.0.2.100", // look: named first, then by address as a number
            "192.0.2.41", "192.0.2.40", TrackerAssessment.Kind.FIND_MY.code, // check: rows 1, 3, 4
            "-50", tile.code, "-80", // note: the stronger first
        )
        val found = StayRules.findings(facts)
        assertEquals(expected, found.map { it.ip ?: it.value ?: "${it.rssi}" })
        assertEquals((1..10).map { "$it" }, found.map { it.id })
        // The same whatever order it was gathered in.
        assertEquals(found, StayRules.findings(StayFacts(facts.hosts.reversed(), facts.senders.reversed(), facts.tags.reversed())))
    }

    /** The case of a name does not matter, those without one come last; then the address as a number, the value, the maker. */
    @Test
    fun orderOfEqualFindings() {
        val hosts = listOf(
            host(5, rtsp = true), host(100, rtsp = true).copy(name = "beta"), host(20, rtsp = true).copy(name = "Beta"),
            host(30, rtsp = true).copy(name = "alpha"), host(31, rtsp = true).copy(name = "Gamma"),
        )
        for (all in listOf(hosts, hosts.reversed())) {
            assertEquals(listOf(30, 20, 100, 31, 5).map { "192.0.2.$it" }, StayRules.findings(StayFacts(all)).map { it.ip })
        }
        // In one row, of one strength: a tag has a value, a sender only a maker, if that.
        val senders = listOf(StaySender(null, -80, 1), StaySender("Ring", -80, 1), StaySender("Arlo", -80, 1))
        val tags = listOf(StayTag(tile, null, -80), StayTag(TrackerAssessment.Kind.CHIPOLO, null, -80))
        val values = listOf(tile.code, TrackerAssessment.Kind.CHIPOLO.code).sorted()
        for (facts in listOf(StayFacts(senders = senders, tags = tags), StayFacts(senders = senders.reversed(), tags = tags.reversed()))) {
            assertEquals(values + listOf("Arlo", "Ring", null), StayRules.findings(facts).map { it.value ?: it.maker })
        }
    }

    /** Only what answers as a camera and is something else is said to look like that as well. */
    @Test
    fun onlyTheFirstRowLooksLikeSomethingElse() {
        val facts = StayFacts(
            hosts = listOf(
                host(20, DeviceArt.TV, rtsp = true), host(21, rtsp = true), host(22, DeviceArt.HUB, rtsp = true), host(23, DeviceArt.TV).copy(maker = "Ring"),
                host(24, DeviceArt.STORAGE).copy(words = listOf("camera")),
            ),
            senders = listOf(StaySender("Ring", -30, 1)), tags = listOf(StayTag(tile, true, -30), StayTag(TrackerAssessment.Kind.CHIPOLO, null, -30)),
        )
        val found = StayRules.findings(facts)
        assertEquals(8, found.size)
        assertEquals(listOf("192.0.2.20"), found.filter { StayRules.otherKind(it) != null }.map { it.ip })
    }

    // The network

    /** AC-9. */
    @Test
    fun anEmptyNetworkIsNotAChecked() {
        val router = host(1).copy(isRouter = true)
        val phone = host(5).copy(isPhone = true)
        val alone = listOf(router, phone)
        assertEquals(StayReason.NO_NEIGHBOURS, StayRules.missed(254, alone, vpn = false, trouble = null))
        assertEquals(StayReason.VPN, StayRules.missed(254, alone, vpn = true, trouble = StayReason.CAPTIVE_PORTAL))
        assertEquals(StayReason.CAPTIVE_PORTAL, StayRules.missed(254, alone, vpn = false, trouble = StayReason.CAPTIVE_PORTAL))
        assertEquals(StayReason.NO_INTERNET, StayRules.missed(254, alone, vpn = false, trouble = StayReason.NO_INTERNET))
        assertNull(StayRules.missed(254, alone + host(9), vpn = false, trouble = StayReason.NO_INTERNET))
        // It may have kept others out of sight.
        assertEquals(StayReason.VPN, StayRules.missed(254, alone + host(9), vpn = true, trouble = null))
        // Known from the neighbour table only: something may answer for it.
        assertEquals(StayReason.NO_NEIGHBOURS, StayRules.missed(254, alone + host(9).copy(answered = false), vpn = false, trouble = null))
    }

    /** AC-9. */
    @Test
    fun aNetworkThatAnswersForAll() {
        assertTrue(StayRules.answersForAll(64, 33))
        assertFalse(StayRules.answersForAll(64, 32))
        // Among a few, all or all but one.
        assertTrue(StayRules.answersForAll(63, 62))
        assertFalse(StayRules.answersForAll(63, 61))
        // Nobody but the router: first of all there are no neighbours.
        assertEquals(StayReason.NO_NEIGHBOURS, StayRules.missed(1, listOf(host(1).copy(isRouter = true)), vpn = false, trouble = null))
        val many = (1..128).map { host(it) }
        assertEquals(StayReason.ANSWERS_FOR_ALL, StayRules.missed(254, many, vpn = false, trouble = null))
        assertNull(StayRules.missed(254, many.take(127), vpn = false, trouble = null))
    }

    // Hardware addresses

    @Test
    fun hardwareAddressesAreCutOut() {
        val written = listOf(
            "AA:BB:CC:00:00:01", "aa-bb-cc-00-00-01", "AA.BB.CC.00.00.01", "AA_BB_CC_00_00_01", "AA BB CC 00 00 01", "aabb.cc00.0001", "AABBCC000001",
            "AABBCC-000001", "aabbcc:000001", "AABBCC.000001",
        )
        for (mac in written) {
            assertEquals(mac, "Camera", StayRules.withoutMac("Camera $mac"))
            assertEquals(mac, "Camera", StayRules.withoutMac("$mac-Camera"))
            assertNull(mac, StayRules.withoutMac(mac))
        }
        // Right after a word, too, even at the price of its last letters.
        assertEquals("Camer", StayRules.withoutMac("CameraAABBCC000001"))
        assertEquals("Camera", StayRules.withoutMac("CameraAA:BB:CC:00:00:01"))
        assertEquals("Camera", StayRules.withoutMac("Cameraaabb.cc00.0001"))
        assertEquals("SN", StayRules.withoutMac("SN0AABBCC0000012"))
        assertNull(StayRules.withoutMac("AABBCC000001AABBCC000002"))
        assertEquals("Cam", StayRules.withoutMac("CamAABBCC000001"))
        assertEquals("Cam_x", StayRules.withoutMac("Cam_AABBCC000001x"))
        assertEquals("Камера", StayRules.withoutMac("КамераAA:BB:CC:00:00:01"))
        for (other in listOf("Camera 192.0.2.20", "Camera AABBCC0001", "SN0AABBCC0000", "AA:BB:CC:00:00", "AABBCC-00001", "AABBCC 000001", "Камера 2")) {
            assertEquals(other, StayRules.withoutMac(other))
        }
    }

    // The verdict

    /** For the verdict any address left out counts. It is told only of a large network: a small one says why by its reason. */
    @Test
    fun coverageIsNamedForALargeNetworkOnly() {
        for ((swept, total, part, large) in listOf(
            listOf(1022, 2046, true, true), listOf(64, 254, true, false), listOf(64, 1022, true, false), listOf(254, 254, false, false),
        )) {
            val record = record(swept = swept as Int, total = total as Int)
            assertEquals("$swept of $total", part to large, record.isPartOfNetwork to record.isLargeNetwork)
            assertEquals("$swept of $total", if (part == true) StayVerdict.PARTIAL else StayVerdict.QUIET, StayRules.verdict(record))
        }
        val stopped = record(missed = mapOf(StayBlock.NETWORK to StayReason.STOPPED), swept = 64)
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(stopped))
    }

    @Test
    fun verdictTakesTheFirstRowThatFits() {
        val look = finding(1, StayWeight.LOOK)
        val check = finding(2, StayWeight.CHECK)
        val note = finding(3, StayWeight.NOTE)
        assertEquals(StayVerdict.LOOK, StayRules.verdict(record(listOf(look, check, note), mapOf(StayBlock.NETWORK to StayReason.TIMED_OUT))))
        assertEquals(StayVerdict.CHECK, StayRules.verdict(record(listOf(check, note))))
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(record(listOf(note), mapOf(StayBlock.NETWORK to StayReason.NOT_AGREED))))
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(record(missed = mapOf(StayBlock.TRACKERS to StayReason.BLUETOOTH_OFF))))
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(record(swept = 1022, total = 65534)))
        assertEquals(StayVerdict.QUIET, StayRules.verdict(record(listOf(note))))
        // No sensor is no worse.
        assertEquals(StayVerdict.QUIET, StayRules.verdict(record(missed = mapOf(StayBlock.AIR to StayReason.NO_SENSOR))))
    }

    @Test
    fun whatIsSortedOutDoesNotCount() {
        assertEquals(StayVerdict.QUIET, StayRules.verdict(record(listOf(finding(1, StayWeight.LOOK, explained = true)))))
        assertEquals(StayVerdict.CHECK, StayRules.verdict(record(listOf(finding(1, StayWeight.LOOK, true), finding(2, StayWeight.CHECK)))))
    }

    @Test
    fun threeCamerasMayBeTheBuildings() {
        val cameras = (1..3).map { finding(it, StayWeight.LOOK) }
        assertTrue(StayRules.hasMany(record(cameras)))
        assertFalse(StayRules.hasMany(record(cameras.take(2) + finding(3, StayWeight.CHECK))))
        assertFalse(StayRules.hasMany(record(cameras.take(2) + finding(3, StayWeight.LOOK, explained = true))))
    }
}
