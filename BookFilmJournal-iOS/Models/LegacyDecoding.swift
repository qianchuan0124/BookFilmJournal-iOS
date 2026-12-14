import Foundation

// New display-only fields must not invalidate library.json written by older builds.
// Swift's synthesized Decodable initializer requires non-optional keys even when a
// property has a default, so provide explicit decoders for the three persisted models.
extension MediaRecord {
    enum CodingKeys: String, CodingKey {
        case id, mediaType, status, title, subjectID, doubanURL, coverURL, localCover, coverSource
        case art, markedDate, effectiveDate, rating, comment, intro, durationMinutes, durationUpdatedAt
        case pages, wordCount, wordCountUpdatedAt, year, releaseDate, isLocalEdited, deletedAt
        case deleteSource, isHidden, summary, communityRating
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        mediaType = try c.decode(MediaType.self, forKey: .mediaType)
        status = try c.decode(RecordStatus.self, forKey: .status)
        title = try c.decode(String.self, forKey: .title)
        subjectID = try c.decode(String.self, forKey: .subjectID)
        doubanURL = try c.decodeIfPresent(String.self, forKey: .doubanURL)
        coverURL = try c.decodeIfPresent(String.self, forKey: .coverURL)
        localCover = try c.decodeIfPresent(Bool.self, forKey: .localCover)
        coverSource = try c.decodeIfPresent(CoverSource.self, forKey: .coverSource)
        art = try c.decode(PosterArt.self, forKey: .art)
        markedDate = try c.decode(Date.self, forKey: .markedDate)
        effectiveDate = try c.decode(Date.self, forKey: .effectiveDate)
        rating = try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        comment = try c.decodeIfPresent(String.self, forKey: .comment) ?? ""
        intro = try c.decodeIfPresent(String.self, forKey: .intro) ?? ""
        durationMinutes = try c.decodeIfPresent(Int.self, forKey: .durationMinutes)
        durationUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .durationUpdatedAt)
        pages = try c.decodeIfPresent(Int.self, forKey: .pages)
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount)
        wordCountUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .wordCountUpdatedAt)
        year = try c.decodeIfPresent(String.self, forKey: .year)
        releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
        isLocalEdited = try c.decodeIfPresent(Bool.self, forKey: .isLocalEdited) ?? false
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        deleteSource = try c.decodeIfPresent(DeleteSource.self, forKey: .deleteSource)
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        communityRating = try c.decodeIfPresent(Double.self, forKey: .communityRating) ?? 0
    }
}

extension DoulistItem {
    enum CodingKeys: String, CodingKey {
        case id, doulistID, mediaType, title, subjectID, isRead, isReadEdited, art
        case durationMinutes, durationUpdatedAt, pages, wordCount, wordCountUpdatedAt, year
        case releaseDate, coverURL, rating, comment, intro, createdAt, summary, communityRating
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        doulistID = try c.decode(UUID.self, forKey: .doulistID)
        mediaType = try c.decode(MediaType.self, forKey: .mediaType)
        title = try c.decode(String.self, forKey: .title)
        subjectID = try c.decode(String.self, forKey: .subjectID)
        isRead = try c.decode(Bool.self, forKey: .isRead)
        isReadEdited = try c.decodeIfPresent(Bool.self, forKey: .isReadEdited)
        art = try c.decode(PosterArt.self, forKey: .art)
        durationMinutes = try c.decodeIfPresent(Int.self, forKey: .durationMinutes)
        durationUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .durationUpdatedAt)
        pages = try c.decodeIfPresent(Int.self, forKey: .pages)
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount)
        wordCountUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .wordCountUpdatedAt)
        year = try c.decodeIfPresent(String.self, forKey: .year)
        releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
        coverURL = try c.decodeIfPresent(String.self, forKey: .coverURL)
        rating = try c.decodeIfPresent(Int.self, forKey: .rating)
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        intro = try c.decodeIfPresent(String.self, forKey: .intro)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        communityRating = try c.decodeIfPresent(Double.self, forKey: .communityRating) ?? 0
    }
}

extension PlanItem {
    enum CodingKeys: String, CodingKey {
        case id, folderID, mediaType, title, subjectID, isRead, isReadEdited, art, statsText, position
        case coverURL, releaseDate, deletedAt, source, sourceID, note, pages, wordCount
        case durationMinutes, statsUpdatedAt, summary, communityRating
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        folderID = try c.decode(UUID.self, forKey: .folderID)
        mediaType = try c.decode(MediaType.self, forKey: .mediaType)
        title = try c.decode(String.self, forKey: .title)
        subjectID = try c.decode(String.self, forKey: .subjectID)
        isRead = try c.decode(Bool.self, forKey: .isRead)
        isReadEdited = try c.decodeIfPresent(Bool.self, forKey: .isReadEdited)
        art = try c.decode(PosterArt.self, forKey: .art)
        statsText = try c.decodeIfPresent(String.self, forKey: .statsText) ?? ""
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        coverURL = try c.decodeIfPresent(String.self, forKey: .coverURL)
        releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        pages = try c.decodeIfPresent(Int.self, forKey: .pages)
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount)
        durationMinutes = try c.decodeIfPresent(Int.self, forKey: .durationMinutes)
        statsUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .statsUpdatedAt)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        communityRating = try c.decodeIfPresent(Double.self, forKey: .communityRating) ?? 0
    }
}
