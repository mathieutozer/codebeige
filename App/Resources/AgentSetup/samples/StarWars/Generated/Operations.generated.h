/*
 * Operations.generated.h
 * Generated query and mutation strings - DO NOT EDIT
 */

#pragma once

namespace StarWars {
namespace Queries {

const char* const allFilms = R"(
query AllFilms {
    allFilms {
        films {
            __typename
            id
            title
            episodeID
            director
            producers
            releaseDate
            openingCrawl
            characterConnection {
                totalCount
            }
            planetConnection {
                totalCount
            }
            starshipConnection {
                totalCount
            }
        }
    }
})";

} // namespace Queries

} // namespace StarWars
