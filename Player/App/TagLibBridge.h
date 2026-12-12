#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// TagLib（CXXTagLib，MPL-1.1 / LGPL-2.1 双许可，按 MPL 使用）读出的一首歌的标签。
@interface HKTagResult : NSObject
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *artist;
@property (nonatomic, copy, nullable) NSString *album;
@property (nonatomic, copy, nullable) NSString *albumArtist;
@property (nonatomic) NSInteger track;
@property (nonatomic) NSInteger disc;
@property (nonatomic) NSInteger year;
/// 秒；0 = 没读到
@property (nonatomic) double duration;
@property (nonatomic, copy, nullable) NSData *art;
/// ReplayGain（REPLAYGAIN_TRACK_GAIN 等）；has* 为 NO 表示没有；峰值 0 = 没有
@property (nonatomic) BOOL hasTrackGain;
@property (nonatomic) BOOL hasAlbumGain;
@property (nonatomic) double trackGain;
@property (nonatomic) double albumGain;
@property (nonatomic) double trackPeak;
@property (nonatomic) double albumPeak;
/// 合辑标记（ID3 TCMP / Vorbis COMPILATION / MP4 cpil）
@property (nonatomic) BOOL compilation;
/// MUSICBRAINZ_ALBUMID
@property (nonatomic, copy, nullable) NSString *mbAlbumId;
/// 1.23.222 MUSICBRAINZ_ARTISTID / MUSICBRAINZ_ALBUMARTISTID（第一个）、ARTISTS 多值
@property (nonatomic, copy, nullable) NSString *mbArtistId;
@property (nonatomic, copy, nullable) NSString *mbAlbumArtistId;
@property (nonatomic, copy, nullable) NSArray<NSString *> *artists;
/// 流派（GENRE）
@property (nonatomic, copy, nullable) NSString *genre;
@property (nonatomic, copy, nullable) NSString *lyrics;
@end

@interface HKTagLib : NSObject
/// data：文件头（必要时拼上尾部 / moov）的字节，不是整首；ext 决定用哪种解析器
+ (nullable HKTagResult *)readData:(NSData *)data ext:(NSString *)ext wantArt:(BOOL)wantArt readProperties:(BOOL)readProperties;
@end

NS_ASSUME_NONNULL_END
