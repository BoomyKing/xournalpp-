#include "ImageExport.h"

#include <algorithm>  // for min, max, sort
#include <cmath>    // for round
#include <cstddef>  // for size_t
#include <memory>   // for __shared_ptr_access, allocat...
#include <utility>  // for move
#include <vector>   // for vector

#include <cairo-svg.h>          // for cairo_svg_surface_create
#include <gdk-pixbuf/gdk-pixbuf.h>  // for gdk_pixbuf_save

#include "control/jobs/BaseExportJob.h"  // for EXPORT_BACKGROUND_NONE, EXPO...
#include "model/Document.h"              // for Document
#include "model/Element.h"               // for ELEMENT_IMAGE
#include "model/Image.h"                 // for Image
#include "model/Layer.h"                 // for Layer
#include "model/PageRef.h"               // for PageRef
#include "model/PageType.h"              // for PageType
#include "model/XojPage.h"               // for XojPage
#include "pdf/base/XojPdfPage.h"         // for XojPdfPageSPtr, XojPdfPage
#include "util/StringUtils.h"            // for char_cast
#include "util/Util.h"                   // for DPI_NORMALIZATION_FACTOR
#include "util/i18n.h"                   // for _
#include "view/DocumentView.h"           // for DocumentView
#include "view/LayerView.h"
#include "view/View.h"
#include "view/background/BackgroundView.h"

#include "GifWriter.h"         // for GifWriter
#include "ProgressListener.h"  // for ProgressListener

using std::string;

namespace {
/// Cairo can't make images larger than this (px)
constexpr double MAX_IMAGE_SIDE = 32000;
/// An exported animation lasts at most this long (ms)...
constexpr int64_t MAX_ANIMATION_DURATION = 30000;
/// ...with at most this many frames, at least this far apart (ms)
constexpr size_t MAX_ANIMATION_FRAMES = 600;
constexpr int64_t MIN_FRAME_DELAY = 20;
/// How long to wait for the frames of a GIF that is still being decoded (ms)
constexpr int DECODE_WAIT = 15000;
constexpr int JPEG_QUALITY = 92;
}  // namespace


ImageExport::ImageExport(Document* doc, fs::path file, ExportGraphicsFormat format,
                         ExportBackgroundType exportBackground, const PageRangeVector& exportRange):
        doc(doc), file(std::move(file)), format(format), exportBackground(exportBackground), exportRange(exportRange) {}

ImageExport::~ImageExport() = default;

/**
 * @brief Set a quality level for PNG exports
 * @param qParam A quality parameter for the export
 */
void ImageExport::setQualityParameter(RasterImageQualityParameter qParam) { this->qualityParameter = qParam; }

/**
 * @brief Set a quality level for PNG exports
 * @param criterion A quality criterion for the export
 * @param value The target value of this criterion
 */
void ImageExport::setQualityParameter(ExportQualityCriterion criterion, int value) {
    this->qualityParameter = RasterImageQualityParameter(criterion, value);
}

/**
 * @brief Select layers to export by parsing str
 * @param rangeStr A string parsed to get a list of layers
 */
void ImageExport::setLayerRange(const char* rangeStr) {
    if (rangeStr) {
        // Use no upper bound for layer indices, as the maximal value can vary between pages
        layerRange =
                std::make_unique<LayerRangeVector>(ElementRange::parse(rangeStr, std::numeric_limits<size_t>::max()));
    }
}

auto ImageExport::renderPage(Document* doc, size_t pageNo, double zoom) -> cairo_surface_t* {
    std::shared_lock<Document> lock(*doc);
    if (pageNo >= doc->getPageCount()) {
        return nullptr;
    }
    ConstPageRef page = doc->getPage(pageNo);
    const double width = page->getWidth(), height = page->getUsedHeight();
    zoom = std::min({zoom, MAX_IMAGE_SIDE / width, MAX_IMAGE_SIDE / height});
    cairo_surface_t* surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, static_cast<int>(std::round(width * zoom)),
                                                          static_cast<int>(std::round(height * zoom)));
    if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
        cairo_surface_destroy(surface);
        return nullptr;
    }
    cairo_t* cr = cairo_create(surface);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    cairo_scale(cr, zoom, zoom);
    if (page->getBackgroundType().isPdfPage()) {
        if (XojPdfPageSPtr pdfPage = doc->getPdfPage(page->getPdfPageNr())) {
            pdfPage->render(cr);
        }
    }
    xoj::view::BackgroundFlags flags;
    flags.showPDF = xoj::view::HIDE_PDF_BACKGROUND;  // drawn above
    flags.showImage = xoj::view::SHOW_IMAGE_BACKGROUND;
    flags.showRuling = xoj::view::SHOW_RULING_BACKGROUND;
    DocumentView view;
    view.drawPage(page, cr, true /* dont render eraseable */, flags);
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    return surface;
}

/**
 * @brief Get the last error message
 * @return The last error message to show to the user
 */
auto ImageExport::getLastErrorMsg() const -> string { return lastError; }

/**
 * @brief Create Cairo surface for a given page
 * @param width the width of the page being exported
 * @param height the height of the page being exported
 * @param id the id of the page being exported
 * @param zoomRatio the zoom ratio for PNG exports with fixed DPI
 *
 * @return the zoom ratio of the current page if the export type is PNG, 0.0 otherwise
 *          The return value may differ from that of the parameter zoomRatio if the export has fixed page width or
 * height (in pixels). In this case, the zoomRatio (and the DPI) is page-dependent as soon as the document has pages of
 * different sizes.
 */
auto ImageExport::createSurface(double width, double height, size_t id, double zoomRatio) -> double {
    switch (this->format) {
        case EXPORT_GRAPHICS_PNG:
        case EXPORT_GRAPHICS_JPG:
        case EXPORT_GRAPHICS_GIF:
            if (this->qualityParameter.getQualityCriterion() == EXPORT_QUALITY_DPI) {
                // (very long endless pages)
                zoomRatio = std::min({zoomRatio, MAX_IMAGE_SIDE / width, MAX_IMAGE_SIDE / height});
            }
            switch (this->qualityParameter.getQualityCriterion()) {
                case EXPORT_QUALITY_WIDTH:
                    zoomRatio = ((double)this->qualityParameter.getValue()) / width;
                    this->surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, this->qualityParameter.getValue(),
                                                               (int)std::round(height * zoomRatio));
                    break;
                case EXPORT_QUALITY_HEIGHT:
                    zoomRatio = ((double)this->qualityParameter.getValue()) / height;
                    this->surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)std::round(width * zoomRatio),
                                                               this->qualityParameter.getValue());
                    break;
                case EXPORT_QUALITY_DPI:  // Use the zoomRatio given as argument
                    this->surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)std::round(width * zoomRatio),
                                                               (int)std::round(height * zoomRatio));
                    break;
            }
            this->cr = cairo_create(this->surface);
            cairo_scale(this->cr, zoomRatio, zoomRatio);
            return zoomRatio;
        case EXPORT_GRAPHICS_SVG:
            this->surface =
                    cairo_svg_surface_create(char_cast(getFilenameWithNumber(id).u8string().c_str()), width, height);
            cairo_svg_surface_restrict_to_version(this->surface, CAIRO_SVG_VERSION_1_2);
            this->cr = cairo_create(this->surface);
            break;
        default:
            this->lastError = _("Unsupported graphics format: ") + std::to_string(this->format);
    }
    return 0.0;
}

/**
 * Free / store the surface
 */
auto ImageExport::freeSurface(size_t id) -> bool {
    cairo_destroy(this->cr);

    cairo_status_t status = CAIRO_STATUS_SUCCESS;
    bool ok = true;
    auto filepath = getFilenameWithNumber(id);
    if (format == EXPORT_GRAPHICS_PNG) {
        status = cairo_surface_write_to_png(surface, char_cast(filepath.u8string().c_str()));
    } else if (format == EXPORT_GRAPHICS_JPG) {
        // JPEG has no transparency: put the page on white
        const int w = cairo_image_surface_get_width(surface), h = cairo_image_surface_get_height(surface);
        cairo_surface_t* flat = cairo_image_surface_create(CAIRO_FORMAT_RGB24, w, h);
        cairo_t* fcr = cairo_create(flat);
        cairo_set_source_rgb(fcr, 1, 1, 1);
        cairo_paint(fcr);
        cairo_set_source_surface(fcr, surface, 0, 0);
        cairo_paint(fcr);
        cairo_destroy(fcr);
        GdkPixbuf* pixbuf = gdk_pixbuf_get_from_surface(flat, 0, 0, w, h);
        cairo_surface_destroy(flat);
        GError* err = nullptr;
        const std::string quality = std::to_string(JPEG_QUALITY);
        ok = pixbuf && gdk_pixbuf_save(pixbuf, char_cast(filepath.u8string().c_str()), "jpeg", &err, "quality",
                                       quality.c_str(), nullptr);
        if (err) {
            g_warning("Could not save JPEG: %s", err->message);
            g_error_free(err);
        }
        if (pixbuf) {
            g_object_unref(pixbuf);
        }
    } else if (format == EXPORT_GRAPHICS_GIF && !gifWritten) {
        cairo_surface_flush(surface);
        GifWriter gif(filepath, cairo_image_surface_get_width(surface), cairo_image_surface_get_height(surface));
        ok = gif.addFrame(cairo_image_surface_get_data(surface), cairo_image_surface_get_stride(surface), 0) &&
             gif.finish();
    }
    gifWritten = false;
    cairo_surface_destroy(surface);

    return ok && status == CAIRO_STATUS_SUCCESS;
}

/**
 * @brief Get a filename with a (page) number appended
 * @param no The appended number. If no==-1, does not append anything.
 * e.g. .../export-2.png, if the no is -1, return .../export.png
 *
 * @return The filename
 */
auto ImageExport::getFilenameWithNumber(size_t no) const -> fs::path {
    if (no == SINGLE_PAGE) {
        // No number to add
        return file;
    }

    auto ext = file.extension();
    auto path(file);
    path.replace_extension();
    (path += (std::string("-") + std::to_string(no))) += ext;
    return path;
}

/**
 * @brief Export a single PNG/SVG page
 * @param pageId The index of the page being exported
 * @param id The number of the page being exported
 * @param zoomRatio The zoom ratio for PNG exports with fixed DPI
 * @param format The format of the exported image
 * @param view A DocumentView for drawing the page
 */
void ImageExport::exportImagePage(size_t pageId, size_t id, double zoomRatio, ExportGraphicsFormat format,
                                  DocumentView& view) {
    std::shared_lock<Document> lock(*doc);
    ConstPageRef page = doc->getPage(pageId);

    // (an endless page stops a little below its content)
    zoomRatio = createSurface(page->getWidth(), page->getUsedHeight(), id, zoomRatio);

    cairo_status_t state = cairo_surface_status(this->surface);
    if (state != CAIRO_STATUS_SUCCESS) {
        this->lastError = _("Error save image #1");
        return;
    }

    auto drawPage = [&]() {
        if (page->getBackgroundType().isPdfPage() && (exportBackground != EXPORT_BACKGROUND_NONE)) {
            // Handle the pdf page separately, to call renderForPrinting for better quality.
            auto pgNo = page->getPdfPageNr();
            XojPdfPageSPtr popplerPage = doc->getPdfPage(pgNo);
            if (!popplerPage) {
                this->lastError = _("Error while exporting the pdf background: I cannot find the pdf page number ");
                this->lastError += std::to_string(pgNo);
            } else if (isRasterFormat(format)) {
                popplerPage->render(cr);
            } else {
                popplerPage->renderForPrinting(cr);
            }
        }

        xoj::view::BackgroundFlags flags;
        flags.showPDF = xoj::view::HIDE_PDF_BACKGROUND;  // Already exported (if any)
        flags.showImage = exportBackground == EXPORT_BACKGROUND_NONE ? xoj::view::HIDE_IMAGE_BACKGROUND :
                                                                       xoj::view::SHOW_IMAGE_BACKGROUND;
        flags.showRuling = exportBackground <= EXPORT_BACKGROUND_UNRULED ? xoj::view::HIDE_RULING_BACKGROUND :
                                                                           xoj::view::SHOW_RULING_BACKGROUND;

        if (layerRange) {
            view.drawLayersOfPage(*layerRange, page, this->cr, true /* dont render eraseable */, flags);
        } else {
            view.drawPage(page, this->cr, true /* dont render eraseable */, flags);
        }
    };

    std::vector<const Image*> animated;
    if (format == EXPORT_GRAPHICS_GIF) {
        for (const Layer* layer: page->getLayersView()) {
            if (!layer->isVisible()) {
                continue;
            }
            for (const Element* e: layer->getElementsView()) {
                if (e->getType() != ELEMENT_IMAGE) {
                    continue;
                }
                const auto* img = static_cast<const Image*>(e);
                if (!img->isGif()) {
                    continue;
                }
                img->getImage();  // starts decoding its frames, if it hasn't been drawn yet
                for (int waited = 0; img->isDecoding() && waited < DECODE_WAIT; waited += 50) {
                    g_usleep(50000);
                }
                if (img->getFrameDelays().size() > 1) {
                    animated.push_back(img);
                }
            }
        }
    }

    if (!animated.empty()) {
        gifWritten = exportAnimatedGif(animated, drawPage, id);
    } else {
        drawPage();
    }

    if (!freeSurface(id)) {
        // could not create this file...
        this->lastError = _("Error save image #2");
        return;
    }
}

auto ImageExport::exportAnimatedGif(const std::vector<const Image*>& images, const std::function<void()>& drawPage,
                                    size_t id) -> bool {
    // the times at which any of the animations shows a new frame, during one loop of the longest one
    struct Animation {
        const Image* image;
        std::vector<int> delays;
        int64_t duration = 0;
    };
    std::vector<Animation> animations;
    int64_t total = 0;
    for (const Image* img: images) {
        Animation a{img, img->getFrameDelays()};
        for (int d: a.delays) {
            a.duration += std::max(d, 1);
        }
        total = std::max(total, a.duration);
        animations.push_back(std::move(a));
    }
    total = std::min(total, MAX_ANIMATION_DURATION);

    std::vector<int64_t> times;
    for (const Animation& a: animations) {
        for (int64_t t = 0; t < total;) {
            for (int d: a.delays) {
                if (t >= total) {
                    break;
                }
                times.push_back(t);
                t += std::max(d, 1);
            }
        }
    }
    std::sort(times.begin(), times.end());
    std::vector<int64_t> frameTimes;
    for (int64_t t: times) {
        if (frameTimes.empty() || t - frameTimes.back() >= MIN_FRAME_DELAY) {
            frameTimes.push_back(t);
        }
    }
    if (frameTimes.size() > MAX_ANIMATION_FRAMES) {
        frameTimes.clear();
        for (size_t i = 0; i < MAX_ANIMATION_FRAMES; i++) {
            frameTimes.push_back(total * static_cast<int64_t>(i) / static_cast<int64_t>(MAX_ANIMATION_FRAMES));
        }
    }

    auto frameAt = [](const Animation& a, int64_t t) -> long {
        t %= a.duration;
        for (size_t f = 0; f < a.delays.size(); f++) {
            const int64_t d = std::max(a.delays[f], 1);
            if (t < d) {
                return static_cast<long>(f);
            }
            t -= d;
        }
        return static_cast<long>(a.delays.size()) - 1;
    };

    // after the first frame, only the animated images (and what is around them) need drawing again
    std::vector<xoj::util::Rectangle<double>> areas;
    for (const Image* img: images) {
        areas.emplace_back(img->boundingRect());
    }

    const int w = cairo_image_surface_get_width(this->surface), h = cairo_image_surface_get_height(this->surface);
    GifWriter gif(getFilenameWithNumber(id), w, h);
    bool ok = true;
    for (size_t i = 0; i < frameTimes.size() && ok; i++) {
        for (const Animation& a: animations) {
            a.image->setExportFrame(frameAt(a, frameTimes[i]));
        }
        cairo_save(this->cr);
        if (i > 0) {
            for (const auto& r: areas) {
                cairo_rectangle(this->cr, r.x - 1, r.y - 1, r.width + 2, r.height + 2);
            }
            cairo_clip(this->cr);
            cairo_set_operator(this->cr, CAIRO_OPERATOR_CLEAR);
            cairo_paint(this->cr);
            cairo_set_operator(this->cr, CAIRO_OPERATOR_OVER);
        }
        drawPage();
        cairo_restore(this->cr);
        cairo_surface_flush(this->surface);
        const int64_t next = i + 1 < frameTimes.size() ? frameTimes[i + 1] : total;
        ok = gif.addFrame(cairo_image_surface_get_data(this->surface), cairo_image_surface_get_stride(this->surface),
                          static_cast<int>(next - frameTimes[i]));
    }
    for (const Animation& a: animations) {
        a.image->setExportFrame(-1);
    }
    ok = ok && gif.finish();
    if (!ok) {
        this->lastError = _("Error saving the GIF: ") + gif.getError();
    }
    return true;  // written (or failed, see lastError)
}

/**
 * @brief Create one Graphics file per page
 * @param stateListener A listener to track the export progress
 */
void ImageExport::exportGraphics(ProgressListener* stateListener) {
    // don't lock the page here for the whole flow, else we get a dead lock...
    // the ui is blocked, so there should be no changes...
    auto count = doc->getPageCount();

    bool onePage = ((this->exportRange.size() == 1) && (this->exportRange[0].first == this->exportRange[0].last));

    std::vector<char> selectedPages(count, 0);
    size_t selectedCount = 0;
    for (PageRangeEntry const& e: this->exportRange) {
        for (size_t x = e.first; x <= e.last; x++) {
            selectedPages[x] = true;
            selectedCount++;
        }
    }

    stateListener->setMaximumState(selectedCount);

    /*
     * Compute the zoomRatio only once if using DPI as a PNG quality criterion
     */
    double zoomRatio = 1.0;
    if (isRasterFormat(this->format) && (this->qualityParameter.getQualityCriterion() == EXPORT_QUALITY_DPI)) {
        zoomRatio = ((double)this->qualityParameter.getValue()) / Util::DPI_NORMALIZATION_FACTOR;
    }

    DocumentView view;
    size_t current = 0;

    for (size_t i = 0; i < count; i++) {
        auto id = i + 1;
        if (onePage) {
            id = SINGLE_PAGE;
        }

        if (selectedPages[i]) {
            exportImagePage(i, id, zoomRatio, format, view);
            stateListener->setCurrentState(++current);
        }
    }
}

RasterImageQualityParameter::RasterImageQualityParameter() = default;
RasterImageQualityParameter::RasterImageQualityParameter(ExportQualityCriterion criterion, int value):
        qualityCriterion(criterion), value(value) {}
RasterImageQualityParameter::~RasterImageQualityParameter() = default;

auto RasterImageQualityParameter::getQualityCriterion() -> ExportQualityCriterion { return qualityCriterion; }

auto RasterImageQualityParameter::getValue() -> int { return value; }
