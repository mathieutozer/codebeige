/*
 * IdentifiedArray.h - Ordered collection with stable ID-based access
 *
 * A lightweight template for collections where elements have a string ID.
 * Provides both index-based and ID-based access with O(n) lookup
 * (appropriate for 68k list sizes of 10-100 items).
 *
 * Elements must have a `std::string id` field (matching the convention
 * used throughout ClassicUI: OutlineItem, Reminders::RemindersList, etc.)
 *
 * Example usage:
 *
 *   struct Item { std::string id; std::string title; };
 *
 *   IdentifiedArray<Item> items;
 *   items.append(Item{"1", "First"});
 *   items.append(Item{"2", "Second"});
 *
 *   const Item* found = items["1"];  // O(n) lookup by ID
 *   items.update(Item{"1", "Updated"});  // Replace in-place by ID
 */

#pragma once

#include <vector>
#include <string>
#include <cstddef>

namespace ClassicUI {

template<typename T>
class IdentifiedArray {
  std::vector<T> mItems;

public:
  IdentifiedArray() = default;

  explicit IdentifiedArray(std::vector<T> items)
    : mItems(std::move(items)) {}

  // Bulk replace all items
  void setItems(std::vector<T> items) {
    mItems = std::move(items);
  }

  // Access by ID (O(n) scan, returns nullptr if not found)
  const T* operator[](const std::string& id) const {
    for (const auto& item : mItems) {
      if (item.id == id) return &item;
    }
    return nullptr;
  }

  T* operator[](const std::string& id) {
    for (auto& item : mItems) {
      if (item.id == id) return &item;
    }
    return nullptr;
  }

  // Access by index
  const T& at(size_t index) const { return mItems.at(index); }
  T& at(size_t index) { return mItems.at(index); }

  size_t count() const { return mItems.size(); }
  bool empty() const { return mItems.empty(); }

  bool contains(const std::string& id) const {
    return indexOf(id) != SIZE_MAX;
  }

  size_t indexOf(const std::string& id) const {
    for (size_t i = 0; i < mItems.size(); ++i) {
      if (mItems[i].id == id) return i;
    }
    return SIZE_MAX;
  }

  // Mutation
  void append(T item) {
    mItems.push_back(std::move(item));
  }

  void remove(const std::string& id) {
    size_t idx = indexOf(id);
    if (idx != SIZE_MAX) {
      mItems.erase(mItems.begin() + idx);
    }
  }

  // Find by id, replace in-place
  void update(const T& item) {
    size_t idx = indexOf(item.id);
    if (idx != SIZE_MAX) {
      mItems[idx] = item;
    }
  }

  // Iteration
  typename std::vector<T>::iterator begin() { return mItems.begin(); }
  typename std::vector<T>::iterator end() { return mItems.end(); }
  typename std::vector<T>::const_iterator begin() const { return mItems.begin(); }
  typename std::vector<T>::const_iterator end() const { return mItems.end(); }

  // Direct access to underlying vector
  const std::vector<T>& items() const { return mItems; }

  // Equality (compares items vector element-by-element)
  bool operator==(const IdentifiedArray& other) const {
    return mItems == other.mItems;
  }
  bool operator!=(const IdentifiedArray& other) const {
    return !(*this == other);
  }
};

} // namespace ClassicUI
