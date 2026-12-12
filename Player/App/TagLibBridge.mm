#import "TagLibBridge.h"

#include <memory>
#include <cmath>
#include <taglib/tbytevectorstream.h>
#include <taglib/tfile.h>
#include <taglib/tag.h>
#include <taglib/tpropertymap.h>
#include <taglib/tvariant.h>
#include <taglib/fileref.h>
#include <taglib/mpegfile.h>
#include <taglib/flacfile.h>
#include <taglib/mp4file.h>
#include <taglib/vorbisfile.h>
#include <taglib/opusfile.h>
#include <taglib/apefile.h>
#include <taglib/wavpackfile.h>
#include <taglib/mpcfile.h>
#include <taglib/trueaudiofile.h>
#include <taglib/dsffile.h>
#include <taglib/dsdifffile.h>
#include <taglib/wavfile.h>
#include <taglib/aifffile.h>
#include <taglib/asffile.h>

@implementation HKTagResult
@end

static NSString *HKStr(const TagLib::String &s) {
    if (s.isEmpty()) return nil;
    NSString *r = [NSString stringWithUTF8String:s.toCString(true)];
    r = [r stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return r.length ? r : nil;
}

static NSInteger HKInt(const TagLib::PropertyMap &p, const char *key) {
    auto it = p.find(key);
    if (it == p.end() || it->second.isEmpty()) return 0;
    return (NSInteger)it->second.front().toInt();   // "1/2" → 1
}

/// "-6.54 dB" → -6.54
static BOOL HKGain(const TagLib::PropertyMap &p, const char *key, double *out) {
    auto it = p.find(key);
    if (it == p.end() || it->second.isEmpty()) return NO;
    NSString *s = HKStr(it->second.front());
    if (!s) return NO;
    NSScanner *sc = [NSScanner scannerWithString:s];
    double v = 0;
    if (![sc scanDouble:&v] || !std::isfinite(v) || std::fabs(v) > 60) return NO;
    *out = v;
    return YES;
}

static TagLib::File *HKOpen(TagLib::IOStream *s, NSString *ext, bool rp) {
    using namespace TagLib;
    NSString *e = ext.lowercaseString;
    if ([e isEqualToString:@"mp3"] || [e isEqualToString:@"mp2"]) return new MPEG::File(s, rp);
    if ([e isEqualToString:@"flac"]) return new FLAC::File(s, rp);
    if ([@[@"m4a", @"m4b", @"mp4", @"alac", @"aac"] containsObject:e]) return new MP4::File(s, rp);
    if ([e isEqualToString:@"ogg"] || [e isEqualToString:@"oga"]) return new Ogg::Vorbis::File(s, rp);
    if ([e isEqualToString:@"opus"]) return new Ogg::Opus::File(s, rp);
    if ([e isEqualToString:@"ape"]) return new APE::File(s, rp);
    if ([e isEqualToString:@"wv"]) return new WavPack::File(s, rp);
    if ([e isEqualToString:@"mpc"]) return new MPC::File(s, rp);
    if ([e isEqualToString:@"tta"]) return new TrueAudio::File(s, rp);
    if ([e isEqualToString:@"dsf"]) return new DSF::File(s, rp);
    if ([e isEqualToString:@"dff"]) return new DSDIFF::File(s, rp);
    if ([e isEqualToString:@"wav"]) return new RIFF::WAV::File(s, rp);
    if ([e isEqualToString:@"aif"] || [e isEqualToString:@"aiff"]) return new RIFF::AIFF::File(s, rp);
    if ([e isEqualToString:@"wma"]) return new ASF::File(s, rp);
    return nullptr;
}

@implementation HKTagLib

+ (HKTagResult *)readData:(NSData *)data ext:(NSString *)ext wantArt:(BOOL)wantArt readProperties:(BOOL)readProperties {
    if (data.length < 12) return nil;
    try {
        TagLib::ByteVector bytes((const char *)data.bytes, (unsigned int)data.length);
        TagLib::ByteVectorStream stream(bytes);
        std::unique_ptr<TagLib::File> file(HKOpen(&stream, ext, readProperties));
        if (!file || !file->isValid()) return nil;
        HKTagResult *r = [HKTagResult new];
        if (TagLib::Tag *t = file->tag()) {
            r.title = HKStr(t->title());
            r.artist = HKStr(t->artist());
            r.album = HKStr(t->album());
            r.year = t->year();
            r.track = t->track();
            r.genre = HKStr(t->genre());
        }
        TagLib::PropertyMap p = file->properties();
        auto aa = p.find("ALBUMARTIST");
        if (aa != p.end() && !aa->second.isEmpty()) r.albumArtist = HKStr(aa->second.front());
        r.disc = HKInt(p, "DISCNUMBER");
        r.compilation = HKInt(p, "COMPILATION") > 0;
        auto mb = p.find("MUSICBRAINZ_ALBUMID");
        if (mb != p.end() && !mb->second.isEmpty()) r.mbAlbumId = HKStr(mb->second.front());
        auto ma = p.find("MUSICBRAINZ_ARTISTID");
        if (ma != p.end() && !ma->second.isEmpty()) r.mbArtistId = HKStr(ma->second.front());
        auto mba = p.find("MUSICBRAINZ_ALBUMARTISTID");
        if (mba != p.end() && !mba->second.isEmpty()) r.mbAlbumArtistId = HKStr(mba->second.front());
        auto ar = p.find("ARTISTS");
        if (ar != p.end() && ar->second.size() > 1) {
            NSMutableArray<NSString *> *list = [NSMutableArray array];
            for (const auto &v : ar->second) { NSString *x = HKStr(v); if (x.length) [list addObject:x]; }
            if (list.count > 1) r.artists = list;
        }
        if (r.track == 0) r.track = HKInt(p, "TRACKNUMBER");
        // 1.23.147 内嵌歌词：ID3 USLT / MP4 ©lyr / Vorbis LYRICS 在 PropertyMap 里都叫 LYRICS
        for (const char *k : {"LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS"}) {
            auto ly = p.find(k);
            if (ly != p.end() && !ly->second.isEmpty()) { r.lyrics = HKStr(ly->second.toString("\n")); break; }
        }
        double g = 0;
        if (HKGain(p, "REPLAYGAIN_TRACK_GAIN", &g)) { r.hasTrackGain = YES; r.trackGain = g; }
        if (HKGain(p, "REPLAYGAIN_ALBUM_GAIN", &g)) { r.hasAlbumGain = YES; r.albumGain = g; }
        if (HKGain(p, "REPLAYGAIN_TRACK_PEAK", &g) && g > 0) r.trackPeak = g;
        if (HKGain(p, "REPLAYGAIN_ALBUM_PEAK", &g) && g > 0) r.albumPeak = g;
        if (readProperties) {
            if (TagLib::AudioProperties *ap = file->audioProperties()) {
                int ms = ap->lengthInMilliseconds();
                if (ms > 0) r.duration = ms / 1000.0;
            }
        }
        if (wantArt) {
            TagLib::List<TagLib::VariantMap> pics = file->complexProperties("PICTURE");
            TagLib::ByteVector best;
            for (const auto &m : pics) {
                TagLib::ByteVector d = m.value("data").toByteVector();
                if (d.isEmpty()) continue;
                if (best.isEmpty()) best = d;
                if (m.value("pictureType").toString() == "Front Cover") { best = d; break; }
            }
            if (!best.isEmpty()) r.art = [NSData dataWithBytes:best.data() length:best.size()];
        }
        if (!r.title && !r.artist && !r.album && !r.art && r.track == 0 && !r.hasTrackGain && !r.hasAlbumGain) return nil;
        return r;
    } catch (...) {
        return nil;
    }
}

@end
