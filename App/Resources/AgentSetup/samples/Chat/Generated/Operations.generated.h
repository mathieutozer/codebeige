/*
 * Operations.generated.h
 * Generated query and mutation strings - DO NOT EDIT
 */

#pragma once

namespace Chat {
namespace Queries {

const char* const chat = R"(
query Chat($threadId: ID!) {
    ready
    threads {
        __typename
        id
        title
        replying
    }
    thread(id: $threadId) {
        __typename
        id
        title
        replying
        error
        messages(last: 30) {
            __typename
            id
            role
            text
        }
    }
})";

const char* const threads = R"(
query Threads {
    ready
    threads {
        __typename
        id
        title
        replying
    }
})";

const char* const newThread = R"(
mutation NewThread {
    newThread {
        __typename
        id
        title
        replying
        error
        messages(last: 30) {
            __typename
            id
            role
            text
        }
    }
})";

const char* const sendMessage = R"(
mutation SendMessage($threadId: ID!, $text: String!) {
    sendMessage(threadId: $threadId, text: $text) {
        __typename
        id
        title
        replying
        error
        messages(last: 30) {
            __typename
            id
            role
            text
        }
    }
})";

} // namespace Queries

} // namespace Chat
