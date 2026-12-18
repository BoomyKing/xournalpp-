/*
 * Xournal++
 *
 * Writes (animated) GIF files
 *
 * @author Xournal++ Team
 * https://github.com/xournalpp/xournalpp
 *
 * @license GNU GPLv2 or later
 */

#pragma once

#include <cstdint>  // for uint8_t, uint32_t
#include <fstream>  // for ofstream
#include <string>   // for string
#include <vector>   // for vector

#include "filesystem.h"  // for path

/**
 * Writes frames into a GIF file as they come. Each frame only stores the part that changed since the previous one,
 * with its own palette of up to 256 colors (made by median cut). Frames that don't change anything just make the
 * previous one last longer. With more than one frame, the GIF loops forever.
 */
class GifWriter {
public:
    GifWriter(fs::path file, int width, int height);
    ~GifWriter();

    GifWriter(const GifWriter&) = delete;
    GifWriter& operator=(const GifWriter&) = delete;

    /**
     * Adds a frame, shown for delayMs milliseconds.
     * @param pixels cairo ARGB32 pixels (premultiplied); transparent parts are put on white
     */
    bool addFrame(const uint8_t* pixels, int stride, int delayMs);

    /// Writes the last frame and closes the file
    bool finish();

    const std::string& getError() const { return error; }

private:
    struct Frame {
        int x = 0, y = 0, w = 0, h = 0;
        std::vector<uint8_t> palette;  // 3 bytes per color
        std::vector<uint8_t> indices;
        int delayMs = 0;
    };

    bool writeFrame(const Frame& frame, bool moreFollow);
    bool writeHeader();

    fs::path file;
    std::ofstream out;
    int width;
    int height;
    std::vector<uint32_t> previous;  ///< the previous frame (0xRRGGBB)
    bool hasPrevious = false;
    Frame pending;
    bool hasPending = false;
    int frameCount = 0;
    int64_t writtenMs = 0;  ///< time of the frames written so far, to round delays without drift
    int64_t writtenCs = 0;
    std::string error;
};
