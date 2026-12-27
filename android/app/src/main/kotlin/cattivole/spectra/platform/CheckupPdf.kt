package cattivole.spectra.platform

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.os.Build
import android.text.Layout
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import android.text.TextUtils
import cattivole.spectra.core.CheckupReport
import cattivole.spectra.core.CheckupReport.Style
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.PageRow
import cattivole.spectra.core.PlacedRow
import cattivole.spectra.core.ReportSheet
import cattivole.spectra.core.ReportSheet.COLUMN
import cattivole.spectra.core.ReportSheet.INK
import cattivole.spectra.core.ReportSheet.MARGIN
import cattivole.spectra.core.ReportSheet.Plate
import cattivole.spectra.core.ReportSheet.QUIET
import cattivole.spectra.core.aroundPart
import cattivole.spectra.core.pages
import cattivole.spectra.core.together
import cattivole.spectra.core.withEndHeld
import cattivole.spectra.ui.tr
import java.io.ByteArrayOutputStream
import kotlin.math.ceil

/**
 * Draws a report on A4 pages, as text that can be selected and searched. [PdfDocument] has no way to set the file's
 * title or author, and writes none of its own.
 */
object CheckupPdf {
    private const val SPACING = 1.2f
    private const val SECTION = 16f

    /** Between a heading, the thin line under it and what follows. */
    private const val BEFORE_RULE = 2f
    private const val AFTER_RULE = 4f

    private const val APP = "Spectra"
    private const val SITE = "veilixlab.com"

    /**
     * Since Android 12 the usual system font is a variable one. In a PDF it falls into pieces of 256 letters each, and a
     * search does not find a word with letters of two of them. This family of the system has a file for each weight and is
     * written whole. Where there is none, the system gives its usual font.
     */
    private val family = if (Build.VERSION.SDK_INT >= 31) "source-sans-pro" else "sans-serif"

    /** How a line looks. [indent] leaves room for what stands before the text. */
    private data class Look(val size: Float, val gap: Float, val bold: Boolean = false, val color: Int = INK, val indent: Float = 0f, val leads: Boolean = false)

    /** How urgent an action is, above it. */
    private val WORD = Look(11f, 14f, bold = true, leads = true)

    private fun look(style: Style) = when (style) {
        Style.TITLE -> Look(23f, 0f, bold = true, leads = true)
        Style.VERDICT -> Look(16f, 16f, bold = true, leads = true)
        Style.HEADING -> Look(16f, 22f, bold = true, leads = true)
        Style.ACTION -> Look(13f, 0f, bold = true, leads = true)
        Style.LABEL -> Look(11f, 7f, bold = true, color = QUIET, leads = true)
        Style.TEXT -> Look(12f, 3f)
        Style.STEP -> Look(12f, 3f, indent = 18f)
        Style.ITEM -> Look(12f, 5f, indent = 12f)
        Style.NOTE -> Look(10.5f, 3f, color = QUIET, indent = 12f)
        Style.FOOTER -> Look(10.5f, 22f, color = QUIET)
    }

    /** The colour only repeats what the word says. */
    private fun color(weight: CheckupWeight): Int = when (weight) {
        CheckupWeight.NOW -> Plate.ACT.bar
        CheckupWeight.SOON -> Plate.IMPROVE.bar
        CheckupWeight.TIP -> QUIET
    }

    /** One row of text, [lead] beside its start. */
    private class Row(val text: StaticLayout, val indent: Float, val lead: StaticLayout?)

    /** What is drawn at once and never torn: one row, or more [on] a plate or with a line under them. */
    private class Piece(val rows: List<PlacedRow<Row>>, val height: Float, val on: Plate? = null, val isRuled: Boolean = false)

    private fun PageRow<List<PlacedRow<Row>>>.piece(on: Plate? = null, isRuled: Boolean = false) =
        PageRow(Piece(content, height, on, isRuled), height, gap, leads)

    /**
     * The whole file; without [icon] the name stands alone. The icon must be immutable, or each page gets its own copy.
     * [PdfDocument.writeTo] does not tell when the stream it writes to fails, so it only writes to memory: who puts the
     * file on the disk will know.
     */
    fun draw(report: CheckupReport, icon: Bitmap?): ByteArray {
        val blocks = report.sections.flatMap { section ->
            section.blocks.mapIndexed { index, lines ->
                // A heading belongs to what is right under it.
                val rows = section.heading.takeIf { index == 0 }?.let(::heading).orEmpty() + pieces(lines)
                // Without one, only the space tells a section from the last one.
                if (index == 0) rows.mapIndexed { at, row -> if (at == 0) row.copy(gap = maxOf(row.gap, SECTION)) else row } else rows
            }
        }
        val pages = pages(withEndHeld(blocks), ReportSheet.Head.NEXT.room, first = ReportSheet.Head.FIRST.room)
        val document = PdfDocument()
        try {
            pages.forEachIndexed { index, pieces ->
                val page = document.startPage(PdfDocument.PageInfo.Builder(ReportSheet.WIDTH, ReportSheet.HEIGHT, index + 1).create())
                // A document with an unfinished page cannot be closed: that would hide what went wrong.
                try {
                    val head = ReportSheet.head(index)
                    head(page.canvas, head, icon, report.title)
                    for (piece in pieces) page.canvas.draw(piece.content, head.text + piece.top)
                    foot(page.canvas, report.day, tr("Page %d of %d", index + 1, pages.size))
                } finally {
                    document.finishPage(page)
                }
            }
            return ByteArrayOutputStream().also(document::writeTo).toByteArray()
        } finally {
            document.close()
        }
    }

    private fun head(canvas: Canvas, head: ReportSheet.Head, icon: Bitmap?, title: String) {
        if (icon != null) {
            val place = RectF(MARGIN, head.top, MARGIN + head.icon, head.top + head.icon)
            val corner = head.icon * ReportSheet.ICON_CORNER
            canvas.save()
            canvas.clipPath(Path().apply { addRoundRect(place, corner, corner, Path.Direction.CW) })
            canvas.drawBitmap(icon, null, place, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
            canvas.restore()
        }
        val name = paint(head.letters, bold = true, INK)
        val base = head.top + (head.icon - name.ascent() - name.descent()) / 2
        canvas.drawText(APP, head.nameAt(icon != null), base, name)
        // The first page has the title under its head.
        if (head != ReportSheet.Head.FIRST) canvas.drawEnd(title, base, paint(9.5f, bold = false, QUIET))
        canvas.drawRect(MARGIN, head.line, MARGIN + COLUMN, head.line + ReportSheet.LINE, Paint().apply {
            shader = LinearGradient(MARGIN, 0f, MARGIN + COLUMN, 0f, ReportSheet.LINE_START, ReportSheet.LINE_END, Shader.TileMode.CLAMP)
        })
    }

    private fun foot(canvas: Canvas, day: String, number: String) {
        val paint = paint(10f, bold = false, QUIET)
        canvas.rule(ReportSheet.FOOT_RULE)
        canvas.drawText(day, MARGIN, ReportSheet.FOOT, paint)
        canvas.drawText(SITE, (ReportSheet.WIDTH - paint.measureText(SITE)) / 2, ReportSheet.FOOT, paint)
        canvas.drawEnd(number, ReportSheet.FOOT, paint)
    }

    private fun Canvas.drawEnd(text: String, base: Float, paint: TextPaint) = drawText(text, MARGIN + COLUMN - paint.measureText(text), base, paint)

    private fun Canvas.rule(y: Float) = drawRect(MARGIN, y, MARGIN + COLUMN, y + ReportSheet.RULE, Paint().apply { color = ReportSheet.RULE_COLOR })

    private fun Canvas.draw(piece: Piece, y: Float) {
        piece.on?.let { plate ->
            val back = RectF(MARGIN + Plate.BAR, y, MARGIN + COLUMN, y + piece.height)
            val corner = Plate.CORNER
            val shape = Path().apply { addRoundRect(back, floatArrayOf(0f, 0f, corner, corner, corner, corner, 0f, 0f), Path.Direction.CW) }
            drawPath(shape, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = plate.back })
            drawRect(MARGIN, y, MARGIN + Plate.BAR, y + piece.height, Paint().apply { color = plate.bar })
        }
        val left = if (piece.on == null) MARGIN else MARGIN + Plate.BAR + Plate.SIDE
        for (row in piece.rows) {
            draw(row.content.text, left + row.content.indent, y + row.top)
            row.content.lead?.let { draw(it, left, y + row.top) }
        }
        if (piece.isRuled) rule(y + piece.height - AFTER_RULE - ReportSheet.RULE)
    }

    private fun Canvas.draw(layout: StaticLayout, x: Float, y: Float) {
        save()
        translate(x, y)
        layout.draw(this)
        restore()
    }

    private fun paint(size: Float, bold: Boolean, color: Int) = TextPaint(TextPaint.ANTI_ALIAS_FLAG or TextPaint.SUBPIXEL_TEXT_FLAG).apply {
        textSize = size
        typeface = Typeface.create(family, if (bold) Typeface.BOLD else Typeface.NORMAL)
        this.color = color
        isLinearText = true
    }

    /** A section's heading is one with the line under it. */
    private fun heading(line: CheckupReport.Line): List<PageRow<Piece>> =
        if (line.style != Style.HEADING) pieces(listOf(line))
        else listOf(together(rows(line), below = BEFORE_RULE + ReportSheet.RULE + AFTER_RULE).piece(isRuled = true))

    /** A verdict is one with what is said under it. */
    private fun pieces(lines: List<CheckupReport.Line>): List<PageRow<Piece>> {
        val plate = lines.firstNotNullOfOrNull { it.verdict }?.let(Plate::of) ?: return lines.flatMap(::rows).map { together(listOf(it)).piece() }
        val rows = lines.flatMap { rows(it, COLUMN - Plate.BAR - 2 * Plate.SIDE) }
        return listOf(together(rows, above = Plate.ABOVE, below = Plate.ABOVE).piece(on = plate))
    }

    /** A line wrapped to the column, each row a text of its own: a page may end after any of them. */
    private fun rows(line: CheckupReport.Line, column: Float = COLUMN): List<PageRow<Row>> {
        val look = look(line.style)
        // How urgent an action is stands above it, and needs no colon there.
        val word = line.weight?.let { rows(line.lead.removeSuffix(":"), WORD.copy(color = color(it)), column) }.orEmpty()
        val rows = rows(line.text, look, column, line.lead.takeIf { line.weight == null }.orEmpty())
        return word + rows
    }

    private fun rows(text: String, look: Look, column: Float, lead: String = ""): List<PageRow<Row>> {
        val paint = paint(look.size, look.bold, look.color)
        val whole = layout(text, paint, column - look.indent)
        return (0 until whole.lineCount).map { index ->
            val start = whole.getLineStart(index)
            val end = whole.getLineVisibleEnd(index)
            val (before, after) = aroundPart(text, start, end)
            val row = layout(TextUtils.concat(before, text.subSequence(start, end), after), paint, column - look.indent)
            val beside = if (index == 0 && lead.isNotEmpty()) layout(lead, paint, look.indent) else null
            PageRow(Row(row, look.indent, beside), row.height * SPACING, if (index == 0) look.gap else 0f, look.leads)
        }
    }

    private fun layout(text: CharSequence, paint: TextPaint, width: Float): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, paint, ceil(width).toInt())
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            // The report is in English or Russian: a row that begins with an Arabic name must not go to the right.
            .setTextDirection(TextDirectionHeuristics.LTR)
            .setIncludePad(false)
            .build()
}
