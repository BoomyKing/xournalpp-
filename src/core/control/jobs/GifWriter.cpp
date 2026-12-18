#include "GifWriter.h"

#include <algorithm>  // for max, min, sort
#include <array>      // for array
#include <utility>    // for move

namespace {

/// Puts a premultiplied ARGB32 pixel on white; returns 0xRRGGBB
inline auto onWhite(uint32_t argb) -> uint32_t {
    const uint32_t a = argb >> 24;
    if (a == 255) {
        return argb & 0xFFFFFF;
    }
    const uint32_t white = 255 - a;  // premultiplied: color = c * a / 255
    const uint32_t r = std::min<uint32_t>(255, ((argb >> 16) & 0xFF) + white);
    const uint32_t g = std::min<uint32_t>(255, ((argb >> 8) & 0xFF) + white);
    const uint32_t b = std::min<uint32_t>(255, (argb & 0xFF) + white);
    return (r << 16) | (g << 8) | b;
}

/// A box of the color histogram (5 bits per channel) for the median cut
struct Box {
    int lo[3];
    int hi[3];  // inclusive
    uint64_t count = 0;
};

inline auto bin(uint32_t rgb) -> int {
    return static_cast<int>(((rgb >> 19) & 0x1F) << 10 | ((rgb >> 11) & 0x1F) << 5 | ((rgb >> 3) & 0x1F));
}

/**
 * Makes a palette of up to 256 colors for the pixels (median cut on a 5-bit-per-channel histogram), and the index
 * of each pixel in it. Colors that are used exactly (up to 256 of them) are kept exactly.
 */
void quantize(const std::vector<uint32_t>& pixels, std::vector<uint8_t>& palette, std::vector<uint8_t>& indices) {
    // few colors (like ink on paper without antialiasing): use them as they are
    {
        std::vector<uint32_t> colors;
        std::vector<uint8_t> seen((1u << 24) / 8, 0);
        bool few = true;
        for (uint32_t p: pixels) {
            uint8_t& bits = seen[p >> 3];
            const uint8_t mask = static_cast<uint8_t>(1u << (p & 7));
            if (!(bits & mask)) {
                if (colors.size() == 256) {
                    few = false;
                    break;
                }
                bits |= mask;
                colors.push_back(p);
            }
        }
        if (few) {
            std::sort(colors.begin(), colors.end());
            palette.clear();
            for (uint32_t c: colors) {
                palette.push_back(static_cast<uint8_t>(c >> 16));
                palette.push_back(static_cast<uint8_t>(c >> 8));
                palette.push_back(static_cast<uint8_t>(c));
            }
            indices.resize(pixels.size());
            for (size_t i = 0; i < pixels.size(); i++) {
                indices[i] = static_cast<uint8_t>(std::lower_bound(colors.begin(), colors.end(), pixels[i]) -
                                                  colors.begin());
            }
            return;
        }
    }

    std::vector<uint32_t> hist(32768, 0);
    std::vector<std::array<uint64_t, 3>> sums(32768, {0, 0, 0});
    // the most common exact color of each bin (majority vote), so that e.g. the paper stays exactly white
    std::vector<uint32_t> major(32768, 0);
    std::vector<int64_t> votes(32768, 0);
    for (uint32_t p: pixels) {
        const int b = bin(p);
        auto& v = votes[static_cast<size_t>(b)];
        if (v == 0) {
            major[static_cast<size_t>(b)] = p;
            v = 1;
        } else {
            v += major[static_cast<size_t>(b)] == p ? 1 : -1;
        }
        hist[static_cast<size_t>(b)]++;
        sums[static_cast<size_t>(b)][0] += (p >> 16) & 0xFF;
        sums[static_cast<size_t>(b)][1] += (p >> 8) & 0xFF;
        sums[static_cast<size_t>(b)][2] += p & 0xFF;
    }
    auto at = [](int r, int g, int b) { return static_cast<size_t>(r << 10 | g << 5 | b); };
    auto shrink = [&](Box& box) {
        int lo[3] = {31, 31, 31}, hi[3] = {0, 0, 0};
        box.count = 0;
        for (int r = box.lo[0]; r <= box.hi[0]; r++) {
            for (int g = box.lo[1]; g <= box.hi[1]; g++) {
                for (int b = box.lo[2]; b <= box.hi[2]; b++) {
                    if (const uint32_t n = hist[at(r, g, b)]) {
                        box.count += n;
                        lo[0] = std::min(lo[0], r), hi[0] = std::max(hi[0], r);
                        lo[1] = std::min(lo[1], g), hi[1] = std::max(hi[1], g);
                        lo[2] = std::min(lo[2], b), hi[2] = std::max(hi[2], b);
                    }
                }
            }
        }
        if (box.count) {
            std::copy(lo, lo + 3, box.lo);
            std::copy(hi, hi + 3, box.hi);
        }
    };

    std::vector<Box> boxes(1);
    boxes[0] = Box{{0, 0, 0}, {31, 31, 31}};
    shrink(boxes[0]);
    while (boxes.size() < 256) {
        // split the box with the most pixels times its longest side
        size_t best = boxes.size();
        uint64_t bestScore = 0;
        for (size_t i = 0; i < boxes.size(); i++) {
            const Box& b = boxes[i];
            const int side = std::max({b.hi[0] - b.lo[0], b.hi[1] - b.lo[1], b.hi[2] - b.lo[2]});
            if (side > 0 && b.count * static_cast<uint64_t>(side) > bestScore) {
                bestScore = b.count * static_cast<uint64_t>(side);
                best = i;
            }
        }
        if (best == boxes.size()) {
            break;
        }
        Box& b = boxes[best];
        int axis = 0;
        for (int a = 1; a < 3; a++) {
            if (b.hi[a] - b.lo[a] > b.hi[axis] - b.lo[axis]) {
                axis = a;
            }
        }
        // median along the axis
        std::vector<uint64_t> slice(32, 0);
        for (int r = b.lo[0]; r <= b.hi[0]; r++) {
            for (int g = b.lo[1]; g <= b.hi[1]; g++) {
                for (int c = b.lo[2]; c <= b.hi[2]; c++) {
                    const int v = axis == 0 ? r : axis == 1 ? g : c;
                    slice[static_cast<size_t>(v)] += hist[at(r, g, c)];
                }
            }
        }
        uint64_t acc = 0;
        int cut = b.lo[axis];
        for (int v = b.lo[axis]; v < b.hi[axis]; v++) {
            acc += slice[static_cast<size_t>(v)];
            cut = v;
            if (acc * 2 >= b.count) {
                break;
            }
        }
        Box upper = b;
        b.hi[axis] = cut;
        upper.lo[axis] = cut + 1;
        shrink(b);
        shrink(upper);
        boxes.push_back(upper);
    }

    // the palette: the average color of each box (or its main color, if most of its pixels have it); each histogram
    // bin maps to its box's color
    palette.clear();
    std::vector<uint8_t> lookup(32768, 0);
    for (size_t i = 0; i < boxes.size(); i++) {
        const Box& b = boxes[i];
        uint64_t n = 0, s[3] = {0, 0, 0};
        size_t top = at(b.lo[0], b.lo[1], b.lo[2]);
        for (int r = b.lo[0]; r <= b.hi[0]; r++) {
            for (int g = b.lo[1]; g <= b.hi[1]; g++) {
                for (int c = b.lo[2]; c <= b.hi[2]; c++) {
                    const size_t k = at(r, g, c);
                    n += hist[k];
                    if (hist[k] > hist[top]) {
                        top = k;
                    }
                    s[0] += sums[k][0], s[1] += sums[k][1], s[2] += sums[k][2];
                    lookup[k] = static_cast<uint8_t>(i);
                }
            }
        }
        if (hist[top] * 2 > n && votes[top] * 2 > static_cast<int64_t>(hist[top]) / 2) {
            palette.push_back(static_cast<uint8_t>(major[top] >> 16));
            palette.push_back(static_cast<uint8_t>(major[top] >> 8));
            palette.push_back(static_cast<uint8_t>(major[top]));
        } else {
            for (uint64_t v: s) {
                palette.push_back(static_cast<uint8_t>(n ? v / n : 0));
            }
        }
    }
    indices.resize(pixels.size());
    for (size_t i = 0; i < pixels.size(); i++) {
        indices[i] = lookup[static_cast<size_t>(bin(pixels[i]))];
    }
}

/// Packs variable-length codes into GIF data sub-blocks
class BitWriter {
public:
    explicit BitWriter(std::vector<uint8_t>& out): out(out) {}
    void put(uint32_t code, int bits) {
        acc |= code << used;
        used += bits;
        while (used >= 8) {
            byte(static_cast<uint8_t>(acc & 0xFF));
            acc >>= 8;
            used -= 8;
        }
    }
    void flush() {
        if (used > 0) {
            byte(static_cast<uint8_t>(acc & 0xFF));
        }
        acc = 0, used = 0;
        if (!block.empty()) {
            out.push_back(static_cast<uint8_t>(block.size()));
            out.insert(out.end(), block.begin(), block.end());
            block.clear();
        }
        out.push_back(0);  // block terminator
    }

private:
    void byte(uint8_t b) {
        block.push_back(b);
        if (block.size() == 255) {
            out.push_back(255);
            out.insert(out.end(), block.begin(), block.end());
            block.clear();
        }
    }
    std::vector<uint8_t>& out;
    std::vector<uint8_t> block;
    uint32_t acc = 0;
    int used = 0;
};

/// GIF's LZW compression of the color indices
void lzw(const std::vector<uint8_t>& indices, int minCodeSize, std::vector<uint8_t>& out) {
    out.push_back(static_cast<uint8_t>(minCodeSize));
    BitWriter bits(out);
    const uint32_t clear = 1u << minCodeSize, end = clear + 1;
    // codes for (prefix code, next index)
    std::vector<int16_t> table(4096 * 256, -1);
    std::vector<size_t> used;
    int codeSize = minCodeSize + 1;
    uint32_t next = end + 1;
    auto reset = [&]() {
        for (size_t k: used) {
            table[k] = -1;
        }
        used.clear();
        codeSize = minCodeSize + 1;
        next = end + 1;
    };
    bits.put(clear, codeSize);
    if (indices.empty()) {
        bits.put(end, codeSize);
        bits.flush();
        return;
    }
    uint32_t prefix = indices[0];
    for (size_t i = 1; i < indices.size(); i++) {
        const uint8_t c = indices[i];
        const size_t key = static_cast<size_t>(prefix) * 256 + c;
        if (table[key] >= 0) {
            prefix = static_cast<uint32_t>(table[key]);
            continue;
        }
        bits.put(prefix, codeSize);
        if (next < 4096) {
            table[key] = static_cast<int16_t>(next);
            used.push_back(key);
            if (next == (1u << codeSize) && codeSize < 12) {
                codeSize++;
            }
            next++;
        } else {
            bits.put(clear, codeSize);
            reset();
        }
        prefix = c;
    }
    bits.put(prefix, codeSize);
    bits.put(end, codeSize);
    bits.flush();
}

inline void put16(std::vector<uint8_t>& out, int v) {
    out.push_back(static_cast<uint8_t>(v & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
}

}  // namespace

GifWriter::GifWriter(fs::path file, int width, int height): file(std::move(file)), width(width), height(height) {}

GifWriter::~GifWriter() {
    if (out.is_open()) {
        out.close();
    }
}

auto GifWriter::writeHeader() -> bool {
    out.open(file, std::ios::binary | std::ios::trunc);
    if (!out) {
        error = "Could not write the file";
        return false;
    }
    std::vector<uint8_t> h = {'G', 'I', 'F', '8', '9', 'a'};
    put16(h, width);
    put16(h, height);
    h.push_back(0);  // no global color table
    h.push_back(0);  // background color
    h.push_back(0);  // aspect ratio
    out.write(reinterpret_cast<const char*>(h.data()), static_cast<std::streamsize>(h.size()));
    return static_cast<bool>(out);
}

auto GifWriter::addFrame(const uint8_t* pixels, int stride, int delayMs) -> bool {
    std::vector<uint32_t> current(static_cast<size_t>(width) * static_cast<size_t>(height));
    for (int y = 0; y < height; y++) {
        const auto* row = reinterpret_cast<const uint32_t*>(pixels + static_cast<ptrdiff_t>(y) * stride);
        for (int x = 0; x < width; x++) {
            current[static_cast<size_t>(y) * static_cast<size_t>(width) + static_cast<size_t>(x)] = onWhite(row[x]);
        }
    }

    // the part that changed
    int x0 = 0, y0 = 0, x1 = width - 1, y1 = height - 1;
    if (hasPrevious) {
        x0 = width, y0 = height, x1 = -1, y1 = -1;
        for (int y = 0; y < height; y++) {
            const size_t row = static_cast<size_t>(y) * static_cast<size_t>(width);
            for (int x = 0; x < width; x++) {
                if (current[row + static_cast<size_t>(x)] != previous[row + static_cast<size_t>(x)]) {
                    x0 = std::min(x0, x), x1 = std::max(x1, x);
                    y0 = std::min(y0, y), y1 = std::max(y1, y);
                }
            }
        }
        if (x1 < 0) {
            // nothing changed: the previous frame lasts longer
            if (hasPending) {
                pending.delayMs += delayMs;
            }
            return true;
        }
    }

    if (hasPending && !writeFrame(pending, true)) {
        return false;
    }

    Frame f;
    f.x = x0, f.y = y0, f.w = x1 - x0 + 1, f.h = y1 - y0 + 1;
    f.delayMs = delayMs;
    std::vector<uint32_t> part;
    part.reserve(static_cast<size_t>(f.w) * static_cast<size_t>(f.h));
    for (int y = y0; y <= y1; y++) {
        const size_t row = static_cast<size_t>(y) * static_cast<size_t>(width);
        part.insert(part.end(), current.begin() + static_cast<ptrdiff_t>(row + static_cast<size_t>(x0)),
                    current.begin() + static_cast<ptrdiff_t>(row + static_cast<size_t>(x1) + 1));
    }
    quantize(part, f.palette, f.indices);
    pending = std::move(f);
    hasPending = true;
    previous = std::move(current);
    hasPrevious = true;
    return true;
}

auto GifWriter::writeFrame(const Frame& frame, bool moreFollow) -> bool {
    if (frameCount == 0 && !writeHeader()) {
        return false;
    }
    std::vector<uint8_t> b;
    if (frameCount == 0 && moreFollow) {
        // an animation: loop forever (NETSCAPE2.0 application extension)
        const uint8_t loop[] = {0x21, 0xFF, 0x0B, 'N', 'E', 'T', 'S', 'C', 'A', 'P', 'E', '2', '.', '0',
                                0x03, 0x01, 0x00, 0x00, 0x00};
        b.insert(b.end(), loop, loop + sizeof(loop));
    }
    // delay in centiseconds, rounded on the total time so that it doesn't drift
    writtenMs += frame.delayMs;
    const int64_t totalCs = (writtenMs + 5) / 10;
    const int delayCs = static_cast<int>(std::min<int64_t>(65535, std::max<int64_t>(0, totalCs - writtenCs)));
    writtenCs += delayCs;

    // graphic control extension: keep the previous frame under this one (disposal 1)
    b.insert(b.end(), {0x21, 0xF9, 0x04, 0x04});
    put16(b, delayCs);
    b.push_back(0);  // transparent color (unused)
    b.push_back(0);

    // image descriptor with a local color table
    int bitsNeeded = 1;
    while ((1u << bitsNeeded) < frame.palette.size() / 3) {
        bitsNeeded++;
    }
    b.push_back(0x2C);
    put16(b, frame.x);
    put16(b, frame.y);
    put16(b, frame.w);
    put16(b, frame.h);
    b.push_back(static_cast<uint8_t>(0x80 | (bitsNeeded - 1)));
    std::vector<uint8_t> table(static_cast<size_t>(3) << bitsNeeded, 0);
    std::copy(frame.palette.begin(), frame.palette.end(), table.begin());
    b.insert(b.end(), table.begin(), table.end());
    lzw(frame.indices, std::max(2, bitsNeeded), b);

    out.write(reinterpret_cast<const char*>(b.data()), static_cast<std::streamsize>(b.size()));
    frameCount++;
    if (!out) {
        error = "Could not write the file";
        return false;
    }
    return true;
}

auto GifWriter::finish() -> bool {
    if (hasPending) {
        if (!writeFrame(pending, false)) {
            return false;
        }
        hasPending = false;
    }
    if (frameCount == 0 && !writeHeader()) {
        return false;
    }
    out.put(0x3B);  // trailer
    out.close();
    if (out.fail()) {
        error = "Could not write the file";
        return false;
    }
    return true;
}
