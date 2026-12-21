package com.snappdf.pro

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.snappdf.pro.Fixtures.file
import com.snappdf.pro.Fixtures.textOf
import com.snappdf.pro.Fixtures.textPdf
import com.snappdf.pro.pdf.PdfCompress
import com.snappdf.pro.pdf.PdfDocs
import com.snappdf.pro.pdf.PdfPages
import com.snappdf.pro.pdf.PdfRaster
import com.snappdf.pro.pdf.SourceDoc
import java.io.File
import com.snappdf.pro.pdf.PdfSecurity
import com.snappdf.pro.pdf.PdfStamp
import com.tom_roush.pdfbox.pdmodel.encryption.AccessPermission
import com.tom_roush.pdfbox.pdmodel.encryption.StandardProtectionPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PdfSecurityTest {

    private fun expectCode(code: String, block: () -> Unit) {
        try {
            block()
            fail("expected $code")
        } catch (e: OpError) {
            assertEquals(code, e.code)
        }
    }

    @Test
    fun protectRequiresPasswordAndUsesAes256() {
        val src = textPdf("plain.pdf", 2, "CONFIDENTIAL")
        val out = file("protected.pdf")
        PdfSecurity.protect(src.path, null, out.path, "s3cret!", null, PdfSecurity.Permissions())
        expectCode(OpError.PASSWORD_REQUIRED) { PdfPages.info(out.path, null) }
        expectCode(OpError.WRONG_PASSWORD) { PdfPages.info(out.path, "wrong") }
        PdfDocs.use(out.path, "s3cret!") { doc ->
            assertTrue(doc.isEncrypted)
            assertEquals(256, doc.encryption.length)
            assertEquals(2, doc.numberOfPages)
        }
        assertTrue(textOf(out.path, password = "s3cret!").contains("CONFIDENTIAL"))
        // The plaintext must not be visible in the file bytes.
        assertFalse(Fixtures.anyStreamContains(out.path, "CONFIDENTIAL"))
    }

    @Test
    fun unlockAndChangePassword() {
        val src = textPdf("pw_src.pdf", 1, "UNLOCKME")
        val locked = file("pw_locked.pdf")
        PdfSecurity.protect(src.path, null, locked.path, "old-pass", null, PdfSecurity.Permissions())

        val changed = file("pw_changed.pdf")
        PdfSecurity.protect(locked.path, "old-pass", changed.path, "new-pass", null, PdfSecurity.Permissions())
        expectCode(OpError.WRONG_PASSWORD) { PdfPages.info(changed.path, "old-pass") }
        assertEquals(1, PdfPages.info(changed.path, "new-pass")["pageCount"])

        val unlocked = file("pw_unlocked.pdf")
        expectCode(OpError.PASSWORD_REQUIRED) { PdfSecurity.unlock(changed.path, null, unlocked.path) }
        PdfSecurity.unlock(changed.path, "new-pass", unlocked.path)
        PdfDocs.use(unlocked.path, null) { assertFalse(it.isEncrypted) }
        assertTrue(textOf(unlocked.path).contains("UNLOCKME"))
    }

    @Test
    fun ownerRestrictionsAreEnforcedWithoutOwnerPassword() {
        val src = textPdf("restrict_src.pdf", 1)
        val restricted = file("restricted.pdf")
        PdfDocs.use(src.path, null) { doc ->
            val ap = AccessPermission().apply {
                setCanModify(false)
                setCanExtractContent(false)
            }
            doc.protect(StandardProtectionPolicy("owner-pw", "", ap).apply { encryptionKeyLength = 256 })
            doc.save(restricted)
        }
        // Opens without a password (empty user password) but changes are refused.
        assertEquals(1, PdfPages.info(restricted.path, null)["pageCount"])
        expectCode(OpError.RESTRICTED) {
            PdfStamp.pageNumbers(
                Fixtures.context, restricted.path, null, file("r_out.pdf").path,
                PdfStamp.PageNumbers("{n}", "bottom-center", 10f, 0xFF000000, 20.0, 1, false, null, null, null),
                OpContext.NONE,
            )
        }
        expectCode(OpError.RESTRICTED) { PdfSecurity.unlock(restricted.path, null, file("r_unlock.pdf").path) }
        expectCode(OpError.RESTRICTED) { PdfPages.extractText(restricted.path, null, null, OpContext.NONE) }
        // With the owner password everything is allowed.
        PdfSecurity.unlock(restricted.path, "owner-pw", file("r_unlocked.pdf").path)
        PdfDocs.use(file("r_unlocked.pdf").path, null) { assertFalse(it.isEncrypted) }
    }

    @Test
    fun allowedModifyDoesNotPermitRemovingOtherOwnerRestrictions() {
        val src = textPdf("partial_permission_src.pdf", 1, "NO-COPY")
        val restricted = file("partial_permission_restricted.pdf")
        PdfSecurity.protect(src.path, null, restricted.path, "user-pass", "owner-pass",
            PdfSecurity.Permissions(print = false, copy = false, modify = true))
        val original = restricted.readBytes()
        assertEquals(false, PdfPages.info(restricted.path, "user-pass")["canExtract"])
        assertEquals(false, PdfPages.info(restricted.path, "user-pass")["canPrint"])
        val output = file("partial_permission_result.pdf")
        expectCode(OpError.RESTRICTED) { PdfSecurity.unlock(restricted.path, "user-pass", output.path) }
        expectCode(OpError.RESTRICTED) { PdfSecurity.protect(restricted.path, "user-pass", output.path, "new", null, PdfSecurity.Permissions()) }
        expectCode(OpError.RESTRICTED) { PdfSecurity.setMetadata(restricted.path, "user-pass", output.path, null, true) }
        expectCode(OpError.RESTRICTED) { PdfPages.merge(listOf(SourceDoc(src.path, null), SourceDoc(restricted.path, "user-pass")), output.path, OpContext.NONE) }
        val imageDir = File(Fixtures.dir, "permission-images").apply { mkdirs() }
        expectCode(OpError.RESTRICTED) { PdfRaster.toImages(restricted.path, "user-pass", null, 72f, "png", 100, imageDir.path, "export", imageDir, OpContext.NONE) }
        assertTrue(imageDir.listFiles().orEmpty().isEmpty())
        assertFalse(output.exists())
        assertTrue(original.contentEquals(restricted.readBytes()))
        PdfSecurity.unlock(restricted.path, "owner-pass", output.path)
        assertTrue(textOf(output.path).contains("NO-COPY"))
        assertEquals(true, PdfPages.info(restricted.path, "owner-pass")["canExtract"])
        assertEquals(true, PdfPages.info(restricted.path, "owner-pass")["canPrint"])
    }

    @Test
    fun restrictedDocumentRejectsIdenticalOwnerAndOpenPasswords() {
        val src = textPdf("same_password_src.pdf", 1)
        val out = file("same_password_out.pdf")
        expectCode(OpError.BAD_ARGS) { PdfSecurity.protect(src.path, null, out.path, "same", "same", PdfSecurity.Permissions(copy = false)) }
        assertFalse(out.exists())
    }

    @Test
    fun compressionPreservesTransparentImageMask() {
        val source = file("masked_source.pdf")
        val bitmap = android.graphics.Bitmap.createBitmap(1200, 1200, android.graphics.Bitmap.Config.ARGB_8888)
        try {
            bitmap.eraseColor(android.graphics.Color.TRANSPARENT)
            val c = android.graphics.Canvas(bitmap)
            c.drawCircle(600f, 600f, 300f, android.graphics.Paint().apply { color = android.graphics.Color.BLUE })
            com.tom_roush.pdfbox.pdmodel.PDDocument().use { doc ->
                val page = com.tom_roush.pdfbox.pdmodel.PDPage(com.tom_roush.pdfbox.pdmodel.common.PDRectangle.A4)
                doc.addPage(page)
                val image = com.tom_roush.pdfbox.pdmodel.graphics.image.LosslessFactory.createFromImage(doc, bitmap)
                com.tom_roush.pdfbox.pdmodel.PDPageContentStream(doc, page).use {
                    // The red underneath must remain visible through transparent
                    // pixels; flattening the image onto white would fail this test.
                    it.setNonStrokingColor(1f, 0f, 0f)
                    it.addRect(10f, 10f, 400f, 400f)
                    it.fill()
                    it.drawImage(image, 10f, 10f, 400f, 400f)
                }
                doc.save(source)
            }
        } finally { bitmap.recycle() }
        val out = file("masked_compressed.pdf")
        val result = PdfCompress.compress(source.path, null, out.path, PdfCompress.Options(72, 0.3f, false), OpContext.NONE)
        assertEquals(0, result.imagesRecompressed)
        PdfDocs.use(out.path, null) { doc ->
            val res = doc.getPage(0).resources
            val img = res.getXObject(res.xObjectNames.first()) as com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
            assertEquals(1200, img.width)
            assertTrue(img.cosObject.getDictionaryObject(com.tom_roush.pdfbox.cos.COSName.SMASK) != null)
        }
        val rendered = com.snappdf.pro.pdf.RasterSession.open(out.path, null, Fixtures.dir).use { it.render(0, 72f) }
        try {
            assertTrue("background visible through transparent image", Fixtures.isRed(rendered.getPixel(35, rendered.height - 385)))
            assertTrue("opaque circle remains blue", Fixtures.isBlue(rendered.getPixel(210, rendered.height - 210)))
        } finally { rendered.recycle() }
    }

    @Test
    fun compressionPreservesColourKeyMask() {
        val source = file("colour_key_source.pdf")
        val bmp = Fixtures.splitBitmap(800, 800).apply { setHasAlpha(false) }
        try {
            com.tom_roush.pdfbox.pdmodel.PDDocument().use { doc ->
                val page = com.tom_roush.pdfbox.pdmodel.PDPage(com.tom_roush.pdfbox.pdmodel.common.PDRectangle.A4)
                doc.addPage(page)
                val image = com.tom_roush.pdfbox.pdmodel.graphics.image.LosslessFactory.createFromImage(doc, bmp)
                val key = com.tom_roush.pdfbox.cos.COSArray().apply {
                    for (v in listOf(255L, 255L, 0L, 0L, 0L, 0L)) add(com.tom_roush.pdfbox.cos.COSInteger.get(v))
                }
                image.cosObject.setItem(com.tom_roush.pdfbox.cos.COSName.MASK, key)
                com.tom_roush.pdfbox.pdmodel.PDPageContentStream(doc, page).use {
                    it.setNonStrokingColor(0f, 1f, 0f)
                    it.addRect(10f, 10f, 400f, 400f)
                    it.fill()
                    it.drawImage(image, 10f, 10f, 400f, 400f)
                }
                doc.save(source)
            }
        } finally { bmp.recycle() }
        val out = file("colour_key_compressed.pdf")
        val result = PdfCompress.compress(source.path, null, out.path, PdfCompress.Options(72, 0.3f, false), OpContext.NONE)
        assertEquals(0, result.imagesRecompressed)
        PdfDocs.use(out.path, null) { doc ->
            val res = doc.getPage(0).resources
            val img = res.getXObject(res.xObjectNames.first()) as com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
            assertEquals(800, img.width)
            assertTrue(img.cosObject.getDictionaryObject(com.tom_roush.pdfbox.cos.COSName.MASK) is com.tom_roush.pdfbox.cos.COSArray)
        }
        val rendered = com.snappdf.pro.pdf.RasterSession.open(out.path, null, Fixtures.dir).use { it.render(0, 72f) }
        try {
            val green = rendered.getPixel(100, rendered.height - 210)
            assertTrue("colour key reveals green background", android.graphics.Color.green(green) > 180 && android.graphics.Color.red(green) < 80 && android.graphics.Color.blue(green) < 80)
            assertTrue("blue half remains blue", Fixtures.isBlue(rendered.getPixel(300, rendered.height - 210)))
        } finally { rendered.recycle() }
    }

    @Test
    fun metadataCanBeEditedAndRemoved() {
        val src = file("meta_src.pdf")
        PdfDocs.use(textPdf("meta_tmp.pdf", 1).path, null) { doc ->
            doc.documentInformation.apply {
                title = "Secret title"
                author = "Jane Doe"
                creator = "Word"
            }
            doc.save(src)
        }
        val edited = file("meta_edit.pdf")
        PdfSecurity.setMetadata(src.path, null, edited.path, PdfSecurity.Metadata("New", "Me", null, "a,b", null, null), false)
        PdfDocs.use(edited.path, null) { doc ->
            assertEquals("New", doc.documentInformation.title)
            assertEquals("Me", doc.documentInformation.author)
            assertNull(doc.documentInformation.creator)
        }
        val stripped = file("meta_strip.pdf")
        PdfSecurity.setMetadata(src.path, null, stripped.path, null, true)
        PdfDocs.use(stripped.path, null) { doc ->
            assertNull(doc.documentInformation.title)
            assertNull(doc.documentInformation.author)
            assertNull(doc.documentCatalog.metadata)
        }
        assertFalse(Fixtures.anyStreamContains(stripped.path, "Jane Doe"))
    }

    @Test
    fun compressionShrinksImagePdfAndKeepsPages() {
        val src = Fixtures.imageHeavyPdf("heavy.pdf", 2)
        val out = file("heavy_small.pdf")
        // LosslessFactory emits a mask on ARGB bitmaps despite the fixture's
        // alpha being completely opaque (Color.rgb). Prove the regression
        // really exercises the redundant-mask path rather than an unmasked image.
        PdfDocs.use(src.path, null) { doc ->
            val resources = doc.getPage(0).resources
            val image = resources.getXObject(resources.xObjectNames.first()) as com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
            assertTrue(image.cosObject.getDictionaryObject(com.tom_roush.pdfbox.cos.COSName.SMASK) != null)
        }
        val originalSize = src.length()
        val r = PdfCompress.compress(src.path, null, out.path, PdfCompress.Options(120, 0.6f, true), OpContext.NONE)
        assertEquals(2, r.pageCount)
        assertTrue("output ${r.outputBytes} < input ${r.inputBytes}", r.outputBytes < r.inputBytes / 3)
        assertEquals(1, r.imagesRecompressed) // shared image is processed once
        assertEquals(originalSize, src.length())
        assertEquals(originalSize, r.inputBytes)
        assertEquals(out.length(), r.outputBytes)
        assertEquals(2, Fixtures.pageCount(out.path))
        assertTrue(textOf(out.path).contains("SCANNED PAGE 2"))
        PdfDocs.use(out.path, null) { doc ->
            val img = doc.getPage(0).resources.xObjectNames.map { doc.getPage(0).resources.getXObject(it) }
                .filterIsInstance<com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject>().first()
            // A4 long side at 120 dpi ~ 1404 px.
            assertTrue("downsampled to ${img.height}", img.height <= 1404)
            assertNull(img.cosObject.getDictionaryObject(com.tom_roush.pdfbox.cos.COSName.SMASK))
        }
    }

    @Test
    fun compressionNeverEnlargesTextOnlyPdf() {
        val src = textPdf("textonly.pdf", 3)
        val out = file("textonly_c.pdf")
        val original = src.readBytes()
        val r = PdfCompress.compress(src.path, null, out.path, PdfCompress.Options(150, 0.7f, false), OpContext.NONE)
        assertEquals(0, r.imagesRecompressed)
        assertEquals(3, r.pageCount)
        assertTrue(r.outputBytes <= r.inputBytes)
        assertEquals(out.length(), r.outputBytes)
        assertTrue(original.contentEquals(src.readBytes()))
        assertTrue(textOf(out.path).contains("PAGE-3"))
    }

    @Test
    fun watermarkAndPageNumbersAreAdded() {
        val src = textPdf("stamp.pdf", 3, rotations = listOf(0, 90, 270))
        val wm = file("stamp_wm.pdf")
        PdfStamp.watermark(
            Fixtures.context, src.path, null, wm.path,
            PdfStamp.Watermark("DRAFT COPY", null, 40f, 0xFFFF0000, 0.3f, -45.0, "center", 0.4, null),
            OpContext.NONE,
        )
        for (i in 0 until 3) assertTrue(Fixtures.compactTextOf(wm.path, i).contains("DRAFTCOPY"))
        val numbered = file("stamp_num.pdf")
        PdfStamp.pageNumbers(
            Fixtures.context, wm.path, null, numbered.path,
            PdfStamp.PageNumbers("Page {n} of {total}", "bottom-center", 10f, 0xFF000000, 24.0, 1, false, "Header text", null, null),
            OpContext.NONE,
        )
        assertTrue(textOf(numbered.path, 0).contains("Page 1 of 3"))
        assertTrue(textOf(numbered.path, 2).contains("Page 3 of 3"))
        assertTrue(textOf(numbered.path, 1).contains("Header text"))
    }
}
