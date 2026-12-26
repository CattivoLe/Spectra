package cattivole.spectra.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DataObject
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.BodyPreview
import cattivole.spectra.core.HttpExchange
import cattivole.spectra.core.HttpField
import cattivole.spectra.core.OpenedValues
import cattivole.spectra.core.ValueDecoder
import cattivole.spectra.core.ValueDecoder.Content
import cattivole.spectra.core.ValueDecoder.Spot
import cattivole.spectra.core.ValueDecoder.Step
import cattivole.spectra.core.ValueDecoder.Token
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** The encoded values of [http], found off the main thread; none until then. */
@Composable
internal fun rememberSpots(http: HttpExchange?): ValueDecoder.Found {
    val found by produceState(ValueDecoder.Found(), http) {
        if (http != null) value = withContext(Dispatchers.Default) { ValueDecoder.inExchange(http) }
    }
    return found
}

/** Opens a value on its own screen: from a request, or from the value numbered [after]. */
private fun open(model: SpectraModel, nav: Navigator, spot: Spot, prior: List<Step> = emptyList(), after: Int? = null) {
    nav.trafficValue(model.traffic.openedValues.add(OpenedValues.Item(spot, prior), after))
}

/** A header or a parameter, with a quiet label under it for each encoded value in it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FieldRow(field: HttpField, spots: List<Spot>, model: SpectraModel, nav: Navigator) {
    Column {
        InfoRow(field.name, field.value, mono = true, copyable = true)
        if (spots.isNotEmpty()) {
            FlowRow(
                Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                for (spot in spots) {
                    // A cookie or a field of JSON is named: there can be several.
                    SpotLabel(if (spot.name == field.name) spot.kind.label else "${spot.name.tail()} · ${spot.kind.label}") { open(model, nav, spot) }
                }
            }
        }
    }
}

/** Grey, like the text around it: it says what the value is written in, not that it is worth a look. */
@Composable
private fun SpotLabel(text: String, onClick: (() -> Unit)?) {
    Text(
        text,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .then(if (onClick != null) Modifier.clickable(onClickLabel = tr("Show what is inside"), role = Role.Button, onClick = onClick) else Modifier)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

/** The encoded values of a body: only their number, until it is tapped. The body does not point at its secrets. */
@Composable
internal fun BodySpots(spots: List<Spot>, model: SpectraModel, nav: Navigator) {
    if (spots.isEmpty()) return
    var shown by rememberSaveable { mutableStateOf(false) }
    Column {
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button) { shown = !shown }.padding(vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                tr("Encoded values: %d", spots.size),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
            Icon(
                if (shown) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (shown) for (spot in spots) SpotRow(spot, Modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button) { open(model, nav, spot) }.padding(vertical = 8.dp))
    }
}

@Composable
private fun SpotRow(spot: Spot, modifier: Modifier) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            spot.name.ifEmpty { tr("The whole body") }.tail(),
            style = MaterialTheme.typography.bodyMedium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        SpotLabel(spot.kind.label, onClick = null)
    }
}

/** The end of a long path: the field itself is there. */
private fun String.tail(): String = if (length > 40) "…" + takeLast(39) else this

/** What a value holds, with a picture drawn off the main thread. [decoded] is null when there was nothing to open. */
private class LoadedValue(val decoded: ValueDecoder.Decoded?, val picture: Bitmap?, val width: Int, val height: Int)

private const val PICTURE_SIDE = 2048

private fun load(decoded: ValueDecoder.Decoded?): LoadedValue {
    val bytes = (decoded?.content as? Content.Image)?.bytes ?: return LoadedValue(decoded, null, 0, 0)
    // A small file can unfold into gigabytes of pixels: its size is asked first.
    val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, size)
    var sample = 1
    while (maxOf(size.outWidth, size.outHeight) / sample > PICTURE_SIDE) sample *= 2
    val picture = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
    return LoadedValue(decoded, picture, size.outWidth, size.outHeight)
}

/** One encoded value opened: the steps to what is inside, and that. */
@Composable
fun DecodedValueScreen(model: SpectraModel, nav: Navigator, number: Int) {
    val item = remember { model.traffic.openedValues[number] }
    if (item == null) {
        SpectraScreen(tr("Encoded value"), onBack = nav::back, overlay = {
            EmptyState(Icons.Rounded.DataObject, tr("Gone"), tr("An opened value is not kept. Open it from the request again."))
        }) {}
        return
    }
    val loaded by produceState<LoadedValue?>(null, item) {
        value = withContext(Dispatchers.Default) { load(ValueDecoder.open(item.spot, item.prior)) }
    }
    SpectraScreen(title = item.spot.name.ifEmpty { tr("Encoded value") }, subtitle = item.spot.kind.label, onBack = nav::back) {
        val value = loaded
        if (value?.decoded == null) {
            freeCard("loading") { Text(tr("Loading…"), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        } else {
            decodedCards(value, value.decoded, item.prior, model, nav, number)
        }
    }
}

/** A value of one's own, pasted or typed: opened by the same rules as those in a request. */
@Composable
fun DecodeTextScreen(model: SpectraModel, nav: Navigator) {
    val opened = model.traffic.openedValues
    // Not `rememberSaveable`: that is written to disk.
    var text by remember { mutableStateOf(opened.draft) }
    val clipboard = LocalClipboardManager.current
    var tooLong by remember { mutableStateOf(false) }
    fun change(to: String) {
        tooLong = to.length > ValueDecoder.PASTED_LIMIT
        text = to.take(ValueDecoder.PASTED_LIMIT)
        opened.draft = text
    }
    val loaded by produceState<LoadedValue?>(null, text) {
        delay(200) // while it is being typed
        value = withContext(Dispatchers.Default) { load(ValueDecoder.openPasted(text)) }
    }
    SpectraScreen(title = tr("Open an encoded value"), onBack = nav::back) {
        freeCard("input") {
            OutlinedTextField(
                value = text,
                onValueChange = ::change,
                modifier = Modifier.fillMaxWidth(),
                label = { Text(tr("JWT, Base64 or URL encoding")) },
                textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii),
                minLines = 3,
                maxLines = 8,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { clipboard.getText()?.let { change(it.text) } }) { Text(tr("Paste")) }
                if (text.isNotEmpty()) TextButton(onClick = { change("") }) { Text(tr("Clear")) }
            }
            if (tooLong) NoteRow(tr("Only the first %d characters were taken.", ValueDecoder.PASTED_LIMIT), warning = true)
        }
        val value = loaded
        when {
            text.isBlank() || value == null -> Unit
            value.decoded == null -> card(key = "nothing", rows = listOf { NoteRow(tr("There is nothing to open in this text."), warning = false) })
            else -> decodedCards(value, value.decoded, emptyList(), model, nav, number = null)
        }
    }
}

private fun LazyListScope.decodedCards(
    loaded: LoadedValue,
    decoded: ValueDecoder.Decoded,
    prior: List<Step>,
    model: SpectraModel,
    nav: Navigator,
    number: Int?,
) {
    val steps = prior + decoded.steps
    val content = decoded.content
    val token = (content as? Content.Jwt)?.token
    card(
        key = "steps",
        footer = tr("Decoded on this phone. Nothing is saved or sent."),
        rows = buildList {
            add { InfoRow(tr("Steps"), (steps.map { it.shown() } + listOfNotNull(content.shown())).joinToString(" → ")) }
            if (decoded.cut) add { NoteRow(tr("Only the start is shown: the packed data is too long or damaged."), warning = true) }
            if (token != null) tokenRows(token)
        },
    )
    fun text(key: String, title: String, text: String) = freeCard(key, header = title) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { BodyTextPreview(text, title, model, nav) }
    }
    when (content) {
        is Content.Jwt -> {
            text("header", tr("Token header"), content.token.header)
            text("payload", tr("Token contents"), content.token.payload)
        }
        is Content.Json -> text("json", tr("Contents"), content.text)
        is Content.Text -> text("text", tr("Contents"), content.text)
        is Content.Image -> freeCard("image", header = tr("Contents")) { Picture(loaded, content.bytes) }
        is Content.Binary -> freeCard("bytes", header = tr("Contents")) { Bytes(content.bytes) }
    }
    val spots = when (content) {
        is Content.Jwt -> content.token.spots
        is Content.Json -> content.spots
        else -> emptyList()
    }
    if (spots.isNotEmpty()) {
        card(
            header = tr("Encoded values: %d", spots.size),
            key = "spots",
            rows = spots.map { spot ->
                {
                    SpotRow(spot, Modifier.clickable(role = Role.Button) { open(model, nav, spot, steps + Step.Field(spot.name), number) }.padding(horizontal = 16.dp, vertical = 12.dp))
                }
            },
        )
    }
}

private fun MutableList<@Composable () -> Unit>.tokenRows(token: Token) {
    val validity = token.validity(System.currentTimeMillis() / 1000)
    fun date(seconds: Long) = dateTime(seconds * 1000)
    add {
        val expires = token.expires
        val expired = validity == Token.Validity.EXPIRED
        InfoRow(
            if (expired) tr("Expired") else tr("Valid until"),
            if (expires == null) tr("no end date") else date(expires),
            valueColor = if (expired) Spectra.colors.warning else MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
    token.notBefore?.let {
        add {
            InfoRow(
                tr("Not valid before"), date(it),
                valueColor = if (validity == Token.Validity.NOT_YET) Spectra.colors.warning else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
    token.issued?.let { add { InfoRow(tr("Issued"), date(it)) } }
    when (token.signature) {
        Token.Signature.ALGORITHM_NONE -> add { NoteRow(tr("The algorithm is “none”: this token has no signature."), warning = true) }
        Token.Signature.MISSING -> add { NoteRow(tr("This token has no signature."), warning = true) }
        Token.Signature.UNCHECKED -> Unit
    }
    add { NoteRow(tr("The signature was not checked: anyone could have written what is inside."), warning = false) }
}

@Composable
private fun Picture(loaded: LoadedValue, bytes: ByteArray) {
    if (loaded.picture == null) {
        Text(tr("Image, %s. This phone cannot draw this format.", byteSize(bytes.size.toLong())), style = MaterialTheme.typography.bodyMedium)
        return
    }
    Image(
        loaded.picture.asImageBitmap(),
        contentDescription = null,
        contentScale = ContentScale.Fit,
        modifier = Modifier.fillMaxWidth().heightIn(max = 480.dp),
    )
    Text(
        tr("Image, %d × %d, %s", loaded.width, loaded.height, byteSize(bytes.size.toLong())),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = 10.dp),
    )
}

@Composable
private fun Bytes(bytes: ByteArray) {
    Text(tr("Binary data, %s.", byteSize(bytes.size.toLong())), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
    val hex = remember(bytes) { BodyPreview.hexDump(bytes) }
    SelectionContainer(Modifier.padding(top = 10.dp)) {
        Text(hex, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
    }
    if (bytes.size > BodyPreview.HEX_LIMIT) {
        Text(tr("The first %s are shown.", byteSize(BodyPreview.HEX_LIMIT.toLong())), style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(top = 10.dp))
    }
}

private fun Step.shown(): String = when (this) {
    Step.Url -> tr("URL encoding")
    Step.Base64 -> "Base64"
    Step.Base64Url -> "Base64url"
    Step.Gzip -> "gzip"
    Step.Deflate -> "deflate"
    Step.Jwt -> "JWT"
    is Step.Field -> name.tail()
}

/** Null for a token: its step has named it. */
private fun Content.shown(): String? = when (this) {
    is Content.Jwt -> null
    is Content.Json -> "JSON"
    is Content.Text -> tr("text")
    is Content.Image -> tr("image")
    is Content.Binary -> tr("bytes")
}
