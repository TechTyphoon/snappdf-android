package com.snappdf.pro.pdf

import android.graphics.Bitmap
import android.graphics.Rect
import com.snappdf.pro.OpContext
import com.snappdf.pro.OpError
import com.tom_roush.pdfbox.cos.COSBase
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.cos.COSStream
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDDocumentInformation
import com.tom_roush.pdfbox.pdmodel.PDResources
import com.tom_roush.pdfbox.pdmodel.graphics.form.PDFormXObject
import com.tom_roush.pdfbox.pdmodel.graphics.image.JPEGFactory
import com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
import java.io.File
import java.util.IdentityHashMap
import kotlin.math.ceil
import kotlin.math.max

object PdfCompress {

    data class Options(
        /** Images are downsampled so they need no more than this resolution at full-page size. */
        val maxDpi: Int,
        /** JPEG quality, 0..1. */
        val jpegQuality: Float,
        val stripMetadata: Boolean,
        /** Convert recompressed images to grayscale. */
        val grayscale: Boolean = false,
    )

    data class Result(
        val inputBytes: Long,
        val outputBytes: Long,
        val imagesRecompressed: Int,
        val imagesKept: Int,
        val pageCount: Int,
    )

    private val SKIP_FILTERS = setOf("JBIG2Decode", "CCITTFaxDecode", "JPXDecode")

    fun compress(input: String, password: String?, output: String, opts: Options, ctx: OpContext): Result {
        if (opts.maxDpi !in 1..600 || !opts.jpegQuality.isFinite() || opts.jpegQuality !in 0f..1f) {
            throw OpError.badArgs("Invalid compression options.")
        }
        val source = File(input).absoluteFile
        val destination = File(output).absoluteFile
        if (source.canonicalFile == destination.canonicalFile) throw OpError.badArgs("Choose a different output file.")
        destination.parentFile?.mkdirs()
        val inputBytes = source.length()
        val staged = File.createTempFile(".compress-", ".pdf", destination.parentFile)
        var recompressed = 0
        var kept = 0
        var canReturnOriginal = false
        try {
            val pageCount = PdfDocs.use(input, password) { doc ->
                PdfDocs.requireModifyPermission(doc)
                canReturnOriginal = !doc.isEncrypted && !opts.stripMetadata && !opts.grayscale
                val replaced = IdentityHashMap<COSBase, PDImageXObject?>()
                val visitedForms = IdentityHashMap<COSBase, Boolean>()
                val pages = doc.pages.toList()
                pages.forEachIndexed { i, page ->
                    ctx.checkCancelled()
                    ctx.progress(i, pages.size)
                    val g = PdfDocs.geometry(page)
                    // Longest side a full-page image needs at maxDpi.
                    val maxPixels = ceil(max(g.displayWidth, g.displayHeight) / 72.0 * opts.maxDpi)
                        .toInt().coerceIn(1, 8192)
                    page.resources?.let {
                        processResources(doc, it, maxPixels, opts, replaced, visitedForms, ctx) { ok ->
                            if (ok) recompressed++ else kept++
                        }
                    }
                    compressContentStreams(page)
                    if (opts.stripMetadata) {
                        page.cosObject.removeItem(COSName.METADATA)
                        page.cosObject.removeItem(COSName.PIECE_INFO)
                        page.cosObject.removeItem(COSName.getPDFName("Thumb"))
                    }
                }
                if (opts.stripMetadata) {
                    doc.documentInformation = PDDocumentInformation().apply { producer = "SnapPDF" }
                    doc.documentCatalog.metadata = null
                    doc.documentCatalog.cosObject.removeItem(COSName.PIECE_INFO)
                }
                ctx.checkCancelled()
                ctx.progress(pages.size, pages.size)
                PdfDocs.save(doc, staged.path)
                pages.size
            }
            // Compression-only requests must never return a larger copy.
            // Do not undo requested metadata removal/grayscale or return an
            // encrypted original in place of an authorised unencrypted copy.
            if (canReturnOriginal && staged.length() >= inputBytes) {
                source.copyTo(staged, overwrite = true)
                kept += recompressed
                recompressed = 0
            }
            PdfDocs.use(staged.path, null) { result ->
                if (result.numberOfPages != pageCount) {
                    throw OpError(OpError.INTERNAL, "Compressed PDF page count could not be verified.")
                }
            }
            ctx.checkCancelled()
            PdfDocs.replaceAtomically(staged, destination)
            return Result(inputBytes, destination.length(), recompressed, kept, pageCount)
        } finally {
            staged.delete()
        }
    }

    private fun processResources(
        doc: PDDocument,
        resources: PDResources,
        maxPixels: Int,
        opts: Options,
        replaced: IdentityHashMap<COSBase, PDImageXObject?>,
        visitedForms: IdentityHashMap<COSBase, Boolean>,
        ctx: OpContext,
        onImage: (Boolean) -> Unit,
    ) {
        for (name in resources.xObjectNames.toList()) {
            ctx.checkCancelled()
            val xobject = try {
                resources.getXObject(name)
            } catch (e: Exception) {
                null
            } ?: continue
            when (xobject) {
                is PDImageXObject -> {
                    val key = xobject.cosObject
                    if (replaced.containsKey(key)) {
                        replaced[key]?.let { resources.put(name, it) }
                        continue
                    }
                    val replacement = try {
                        recompress(doc, xobject, maxPixels, opts, ctx)
                    } catch (e: OpError) {
                        if (e.code == OpError.CANCELLED) throw e
                        null
                    } catch (e: OutOfMemoryError) {
                        null
                    } catch (e: Exception) {
                        null
                    }
                    replaced[key] = replacement
                    if (replacement != null) {
                        resources.put(name, replacement)
                        onImage(true)
                    } else {
                        onImage(false)
                    }
                }
                is PDFormXObject -> {
                    val key = xobject.cosObject
                    if (visitedForms.put(key, true) == null) {
                        xobject.resources?.let { processResources(doc, it, maxPixels, opts, replaced, visitedForms, ctx, onImage) }
                    }
                }
            }
        }
    }

    /** Returns a smaller replacement image, or null to keep the original. */
    private fun recompress(doc: PDDocument, image: PDImageXObject, maxPixels: Int, opts: Options, ctx: OpContext): PDImageXObject? {
        val stream: COSStream = image.cosObject
        // JPEG is opaque. Never recompress real transparency or colour-key masks.
        // PDFBox creates a redundant soft mask for opaque ARGB bitmaps too; allow
        // only a mask proven fully opaque at the original resolution.
        if (stream.getDictionaryObject(COSName.MASK) != null) return null
        if (image.isStencil) return null
        if (image.width.toLong() * image.height < 96L * 96) return null
        if (image.bitsPerComponent == 1) return null
        val filters = image.stream.filters.map { it.name }
        if (filters.any { it in SKIP_FILTERS }) return null
        val colorSpaceName = runCatching { image.colorSpace.name }.getOrNull()
        if (colorSpaceName == "Indexed" && filters.contains("FlateDecode") && image.width.toLong() * image.height < 1_000_000L) return null

        val originalBytes = stream.length
        val longest = max(image.width, image.height)
        val alreadyJpeg = filters.contains("DCTDecode")
        // Leave JPEGs that are already at or below the target resolution
        // alone: recompressing them only adds generation loss.
        if (alreadyJpeg && longest <= maxPixels && opts.jpegQuality >= 0.8f && !opts.grayscale) return null

        val softMask = stream.getDictionaryObject(COSName.SMASK)
        if (softMask != null && (softMask !is COSStream || !isFullyOpaque(softMask, image, ctx))) return null
        var subsample = 1
        while (subsample <= Int.MAX_VALUE / 2 && longest / (subsample * 2) >= maxPixels) subsample *= 2
        // Skip decoding a huge proven-inert mask. Restore its exact original
        // reference immediately, even if image decoding fails. It is not copied
        // into the new JPEG; unchanged originals keep their masks.
        val originalMask = stream.getItem(COSName.SMASK)
        val bitmap: Bitmap = try {
            if (softMask != null) stream.removeItem(COSName.SMASK)
            image.getImage(Rect(0, 0, image.width, image.height), subsample)
        } finally {
            if (softMask != null && originalMask != null) stream.setItem(COSName.SMASK, originalMask)
        } ?: return null
        var scaled = bitmap
        try {
            val currentLongest = max(bitmap.width, bitmap.height)
            if (currentLongest > maxPixels) {
                val s = maxPixels.toFloat() / currentLongest
                scaled = Bitmap.createScaledBitmap(bitmap, max(1, (bitmap.width * s).toInt()), max(1, (bitmap.height * s).toInt()), true)
            }
            val opaque = if (opts.grayscale) toGray(scaled) else PdfCreate.flattenOnWhite(scaled)
            val replacement = try {
                JPEGFactory.createFromImage(doc, opaque, opts.jpegQuality)
            } finally {
                if (opaque !== scaled) opaque.recycle()
            }
            if (replacement.cosObject.length >= originalBytes * 0.95) return null
            stream.getDictionaryObject(COSName.INTERPOLATE)?.let { replacement.cosObject.setItem(COSName.INTERPOLATE, it) }
            return replacement
        } finally {
            if (scaled !== bitmap) scaled.recycle()
            bitmap.recycle()
        }
    }

    /** Only accept the simple DeviceGray/8-bit full-size soft mask produced
     * for opaque ARGB input. Decode the complete stream, not a sample. A
     * single transparent value, unusual decode, malformed/truncated data or
     * unsupported mask leaves the original image untouched.
     */
    private fun isFullyOpaque(mask: COSStream, image: PDImageXObject, ctx: OpContext): Boolean {
        if (mask.getDictionaryObject(COSName.COLORSPACE) != COSName.getPDFName("DeviceGray") ||
            mask.getInt(COSName.BITS_PER_COMPONENT) != 8 ||
            mask.getInt(COSName.WIDTH) != image.width || mask.getInt(COSName.HEIGHT) != image.height ||
            listOf(COSName.DECODE, COSName.MATTE, COSName.MASK, COSName.SMASK, COSName.IMAGE_MASK, COSName.DECODE_PARMS)
                .any { mask.getDictionaryObject(it) != null }) return false
        val filter = mask.getDictionaryObject(COSName.FILTER)
        if (filter != null && filter != COSName.FLATE_DECODE) return false
        var remaining = image.width.toLong() * image.height
        // Do not scan unbounded decompression bombs solely to prove a mask opaque.
        if (remaining <= 0L || remaining > 32_000_000L) return false
        mask.createInputStream().use { input ->
            val buffer = ByteArray(8192)
            while (remaining > 0L) {
                ctx.checkCancelled()
                val count = input.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                if (count <= 0) return false
                for (i in 0 until count) if (buffer[i] != 0xff.toByte()) return false
                remaining -= count
            }
            return input.read() == -1
        }
    }

    private fun toGray(src: Bitmap): Bitmap {
        val out = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(out)
        canvas.drawColor(android.graphics.Color.WHITE)
        val paint = android.graphics.Paint().apply {
            colorFilter = android.graphics.ColorMatrixColorFilter(android.graphics.ColorMatrix().apply { setSaturation(0f) })
        }
        canvas.drawBitmap(src, 0f, 0f, paint)
        out.setHasAlpha(false)
        return out
    }

    /** Applies Flate compression to uncompressed page content streams. */
    private fun compressContentStreams(page: com.tom_roush.pdfbox.pdmodel.PDPage) {
        val contents = page.cosObject.getDictionaryObject(COSName.CONTENTS)
        val streams = when (contents) {
            is COSStream -> listOf(contents)
            is com.tom_roush.pdfbox.cos.COSArray -> contents.mapNotNull { (if (it is com.tom_roush.pdfbox.cos.COSObject) it.getObject() else it) as? COSStream }
            else -> emptyList()
        }
        for (s in streams) {
            if (s.filters != null) continue
            val data = s.createRawInputStream().use { it.readBytes() }
            if (data.size < 256) continue
            s.createOutputStream(COSName.FLATE_DECODE).use { it.write(data) }
        }
    }
}
