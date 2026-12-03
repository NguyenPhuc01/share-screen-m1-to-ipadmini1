#import "H264Format.h"

static NSData *BuildAVCC(NSData *sps, NSData *pps) {
    if (sps.length < 4 || pps.length == 0) return nil;

    NSMutableData *avcC = [NSMutableData dataWithCapacity:11 + sps.length + pps.length];
    uint8_t header[6];
    header[0] = 1; // configurationVersion
    header[1] = ((const uint8_t *)sps.bytes)[1]; // AVCProfileIndication
    header[2] = ((const uint8_t *)sps.bytes)[2]; // profile_compatibility
    header[3] = ((const uint8_t *)sps.bytes)[3]; // AVCLevelIndication
    header[4] = 0xFF; // lengthSizeMinusOne = 3 → 4-byte NAL lengths
    header[5] = 0xE1; // numOfSequenceParameterSets = 1
    [avcC appendBytes:header length:6];

    uint8_t spsLen[2] = {(uint8_t)((sps.length >> 8) & 0xFF), (uint8_t)(sps.length & 0xFF)};
    [avcC appendBytes:spsLen length:2];
    [avcC appendData:sps];

    uint8_t ppsCount = 1;
    [avcC appendBytes:&ppsCount length:1];
    uint8_t ppsLen[2] = {(uint8_t)((pps.length >> 8) & 0xFF), (uint8_t)(pps.length & 0xFF)};
    [avcC appendBytes:ppsLen length:2];
    [avcC appendData:pps];
    return avcC;
}

// Đọc bit/exp-Golomb tối thiểu để lấy kích thước từ SPS.
typedef struct {
    const uint8_t *data;
    size_t length;
    size_t bitPos;
} BitReader;

static int ReadBits(BitReader *r, int count) {
    int value = 0;
    for (int i = 0; i < count; i++) {
        size_t byteIndex = r->bitPos / 8;
        if (byteIndex >= r->length) return 0;
        int bit = (r->data[byteIndex] >> (7 - (r->bitPos % 8))) & 1;
        value = (value << 1) | bit;
        r->bitPos++;
    }
    return value;
}

static uint32_t ReadUE(BitReader *r) {
    int zeros = 0;
    while (ReadBits(r, 1) == 0 && zeros < 31) zeros++;
    uint32_t value = (1u << zeros) - 1u + (uint32_t)ReadBits(r, zeros);
    return value;
}

static int ReadSE(BitReader *r) {
    uint32_t ue = ReadUE(r);
    if (ue & 1) return (int)((ue + 1) / 2);
    return -(int)(ue / 2);
}

static BOOL ParseSPSDimensions(NSData *sps, int *outWidth, int *outHeight) {
    if (sps.length < 4) return NO;
    // Bỏ NAL header (1 byte); không xử lý emulation prevention cho SPS ngắn của Baseline.
    BitReader r = {sps.bytes + 1, sps.length - 1, 0};
    int profileIdc = ReadBits(&r, 8);
    ReadBits(&r, 8); // constraint flags + reserved
    ReadBits(&r, 8); // level_idc
    ReadUE(&r); // seq_parameter_set_id

    if (profileIdc == 100 || profileIdc == 110 || profileIdc == 122 || profileIdc == 244 ||
        profileIdc == 44 || profileIdc == 83 || profileIdc == 86 || profileIdc == 118 ||
        profileIdc == 128 || profileIdc == 138 || profileIdc == 139 || profileIdc == 134) {
        uint32_t chroma = ReadUE(&r);
        if (chroma == 3) ReadBits(&r, 1);
        ReadUE(&r); // bit_depth_luma_minus8
        ReadUE(&r); // bit_depth_chroma_minus8
        ReadBits(&r, 1); // qpprime_y_zero_transform_bypass_flag
        if (ReadBits(&r, 1)) { // seq_scaling_matrix_present_flag
            int count = (chroma != 3) ? 8 : 12;
            for (int i = 0; i < count; i++) {
                if (!ReadBits(&r, 1)) continue;
                int lastScale = 8, nextScale = 8;
                int size = i < 6 ? 16 : 64;
                for (int j = 0; j < size; j++) {
                    if (nextScale != 0) {
                        int delta = ReadSE(&r);
                        nextScale = (lastScale + delta + 256) % 256;
                    }
                    lastScale = (nextScale == 0) ? lastScale : nextScale;
                }
            }
        }
    }

    ReadUE(&r); // log2_max_frame_num_minus4
    uint32_t pocType = ReadUE(&r);
    if (pocType == 0) {
        ReadUE(&r);
    } else if (pocType == 1) {
        ReadBits(&r, 1);
        ReadSE(&r);
        ReadSE(&r);
        uint32_t cycle = ReadUE(&r);
        for (uint32_t i = 0; i < cycle; i++) ReadSE(&r);
    }
    ReadUE(&r); // max_num_ref_frames
    ReadBits(&r, 1); // gaps_in_frame_num_value_allowed_flag
    uint32_t widthMbs = ReadUE(&r);
    uint32_t heightMap = ReadUE(&r);
    int frameMbsOnly = ReadBits(&r, 1);
    if (!frameMbsOnly) ReadBits(&r, 1);
    ReadBits(&r, 1); // direct_8x8_inference_flag

    int cropLeft = 0, cropRight = 0, cropTop = 0, cropBottom = 0;
    if (ReadBits(&r, 1)) {
        cropLeft = (int)ReadUE(&r);
        cropRight = (int)ReadUE(&r);
        cropTop = (int)ReadUE(&r);
        cropBottom = (int)ReadUE(&r);
    }

    int width = (int)((widthMbs + 1) * 16) - (cropLeft + cropRight) * 2;
    int height = (int)((2 - frameMbsOnly) * (heightMap + 1) * 16) - (cropTop + cropBottom) * 2 * (2 - frameMbsOnly);
    if (width <= 0 || height <= 0) return NO;
    *outWidth = width;
    *outHeight = height;
    return YES;
}

CMVideoFormatDescriptionRef IPMCreateFormatDescriptionFromSPSPPS(NSData *sps, NSData *pps, int fallbackWidth, int fallbackHeight) {
    NSData *avcC = BuildAVCC(sps, pps);
    if (!avcC) return NULL;

    int width = fallbackWidth;
    int height = fallbackHeight;
    ParseSPSDimensions(sps, &width, &height);

    NSDictionary *atoms = @{@"avcC": avcC};
    NSDictionary *extensions = @{
        (__bridge NSString *)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: atoms
    };

    CMVideoFormatDescriptionRef format = NULL;
    OSStatus status = CMVideoFormatDescriptionCreate(
        kCFAllocatorDefault,
        kCMVideoCodecType_H264,
        width,
        height,
        (__bridge CFDictionaryRef)extensions,
        &format);
    return status == noErr ? format : NULL;
}
