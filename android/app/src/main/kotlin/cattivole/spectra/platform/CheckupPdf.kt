package cattivole.spectra.platform

import android.graphics.Canvas
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.SpannableString
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.style.ForegroundColorSpan
import cattivole.spectra.core.CheckupReport
import cattivole.spectra.core.CheckupReport.Style
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.PageRow
import cattivole.spectra.core.pages
import cattivole.spectra.ui.tr
import java.io.OutputStream
import kotlin.math.ceil

/**
 * Draws a report on A4 pages, as text that can be selected and searched. [PdfDocument] has no way to set the file's
 * title or author, and writes none of its own.
 */
object CheckupPdf {
    // In points, 72 to an inch.
    private const val WIDTH = 595
    private const val HEIGHT = 842
    private const val MARGIN = 48f
    private const val COLUMN = WIDTH - 2 * MARGIN

    /** The foot of a page is inside its lower margin. */
    private const val FOOT = HEIGHT - 32f
    private const val SPACING = 1.2f

    private const val INK = 0xFF1B1B1F.toInt()
    private const val QUIET = 0xFF5B5E66.toInt()

    /** How a line looks. [indent] leaves room for what stands before the text; without it that is part of the text. */
    private class Look(val size: Float, val gap: Float, val bold: Boolean = false, val color: Int = INK, val indent: Float = 0f, val leads: Boolean = false)

    private fun look(style: Style) = when (style) {
        Style.TITLE -> Look(22f, 0f, bold = true, leads = true)
        Style.VERDICT -> Look(15f, 16f, bold = true, leads = true)
        Style.HEADING -> Look(15f, 22f, bold = true, leads = true)
        Style.ACTION -> Look(12f, 14f, bold = true, leads = true)
        Style.LABEL -> Look(10f, 7f, bold = true, color = QUIET, leads = true)
        Style.TEXT -> Look(11f, 3f)
        Style.STEP -> Look(11f, 3f, indent = 18f)
        Style.ITEM -> Look(11f, 5f, indent = 12f)
        Style.NOTE -> Look(9.5f, 3f, color = QUIET, indent = 12f)
        Style.FOOTER -> Look(9.5f, 22f, color = QUIET)
    }

    /** The colour only repeats what the word says. */
    private fun color(weight: CheckupWeight): Int = when (weight) {
        CheckupWeight.NOW -> 0xFFB3261E.toInt()
        CheckupWeight.SOON -> 0xFF8A5000.toInt()
        CheckupWeight.TIP -> QUIET
    }

    /** One row of text, [lead] beside its start. */
    private class Row(val text: StaticLayout, val indent: Float, val lead: StaticLayout?)

    fun write(report: CheckupReport, out: OutputStream) {
        val blocks = report.sections.flatMap { section ->
            // A heading belongs to what is right under it.
            section.blocks.mapIndexed { index, lines -> (listOfNotNull(section.heading.takeIf { index == 0 }) + lines).flatMap(::rows) }
        }
        val pages = pages(blocks, HEIGHT - 2 * MARGIN)
        val document = PdfDocument()
        try {
            pages.forEachIndexed { index, rows ->
                val page = document.startPage(PdfDocument.PageInfo.Builder(WIDTH, HEIGHT, index + 1).create())
                for (row in rows) {
                    page.canvas.draw(row.content.text, MARGIN + row.content.indent, MARGIN + row.top)
                    row.content.lead?.let { page.canvas.draw(it, MARGIN, MARGIN + row.top) }
                }
                foot(page.canvas, report.day, tr("Page %d of %d", index + 1, pages.size))
                document.finishPage(page)
            }
            document.writeTo(out)
        } finally {
            document.close()
        }
    }

    private fun foot(canvas: Canvas, day: String, number: String) {
        val paint = paint(9f, bold = false, QUIET)
        canvas.drawText(day, MARGIN, FOOT, paint)
        canvas.drawText(number, WIDTH - MARGIN - paint.measureText(number), FOOT, paint)
    }

    private fun Canvas.draw(layout: StaticLayout, x: Float, y: Float) {
        save()
        translate(x, y)
        layout.draw(this)
        restore()
    }

    private fun paint(size: Float, bold: Boolean, color: Int) = TextPaint(TextPaint.ANTI_ALIAS_FLAG or TextPaint.SUBPIXEL_TEXT_FLAG).apply {
        textSize = size
        typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        this.color = color
        isLinearText = true
    }

    /** A line wrapped to the column, each row a text of its own: a page may end after any of them. */
    private fun rows(line: CheckupReport.Line): List<PageRow<Row>> {
        val look = look(line.style)
        val paint = paint(look.size, look.bold, look.color)
        val beside = look.indent > 0
        val text = if (beside || line.lead.isEmpty()) line.text else SpannableString("${line.lead} ${line.text}").apply {
            line.weight?.let { setSpan(ForegroundColorSpan(color(it)), 0, line.lead.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE) }
        }
        val whole = layout(text, paint, COLUMN - look.indent)
        return (0 until whole.lineCount).map { index ->
            val row = layout(text.subSequence(whole.getLineStart(index), whole.getLineVisibleEnd(index)), paint, COLUMN - look.indent)
            val lead = if (beside && index == 0 && line.lead.isNotEmpty()) layout(line.lead, paint, look.indent) else null
            PageRow(Row(row, look.indent, lead), row.height * SPACING, if (index == 0) look.gap else 0f, look.leads)
        }
    }

    private fun layout(text: CharSequence, paint: TextPaint, width: Float): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, paint, ceil(width).toInt())
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setIncludePad(false)
            .build()
}
