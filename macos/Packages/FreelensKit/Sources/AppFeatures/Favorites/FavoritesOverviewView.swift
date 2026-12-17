/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The favorites of the sidebar, in their order. A drag changes the order, a click opens the page
/// of a favorite, and the button at the end removes it. A favorite this cluster does not have
/// shows dimmed.
struct FavoritesOverviewView: View {
  let feature: FavoritesFeature

  var body: some View {
    let store = feature.store
    let favorites = store.items
    Group {
      if favorites.isEmpty {
        ContentUnavailableView(
          "No favorites yet", systemImage: "star",
          description: Text("Hover over any sidebar item and click the pin icon to add it here."))
      } else {
        List {
          Section {
            ForEach(favorites) { favorite in
              FavoriteRow(feature: feature, favorite: favorite)
            }
            .onMove { from, to in
              guard let start = from.first else { return }
              // `onMove` gives the place before which the item goes; the store takes the index the
              // item ends at.
              store.reorder(from: start, to: to > start ? to - 1 : to)
            }
          } header: {
            HStack {
              Text(favorites.count == 1 ? "1 item" : "\(favorites.count) items")
              Spacer()
              Toggle(
                "Use short names",
                isOn: Binding { store.useShortNames } set: { store.setUseShortNames($0) })
            }
          }
        }
        .listStyle(.inset)
      }
    }
    .navigationTitle("Favorites")
  }
}

struct FavoriteRow: View {
  let feature: FavoritesFeature
  let favorite: FavoriteItem

  var body: some View {
    let isAvailable = feature.isAvailable(favorite)
    HStack(spacing: 10) {
      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Button {
        if isAvailable { feature.open(favorite) }
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text(favorite.title)
            .foregroundStyle(isAvailable ? .primary : .secondary)
          if !isAvailable {
            Text("Not available in this cluster")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      Button {
        feature.store.remove(favorite.id)
      } label: {
        Label("Remove from favorites", systemImage: "xmark")
          .labelStyle(.iconOnly)
      }
      .buttonStyle(.borderless)
      .help("Remove from favorites")
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
    .accessibilityActions {
      Button("Remove from favorites") { feature.store.remove(favorite.id) }
    }
  }
}
