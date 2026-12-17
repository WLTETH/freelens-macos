/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The sidebar of the catalog: Browse, then the categories with their icons.
struct CatalogMenuView: View {
  let feature: CatalogFeature

  var body: some View {
    List(selection: selection) {
      Section("Catalog") {
        Text("Browse")
          .tag(CatalogFeature.browseTab)
      }
      Section("Categories") {
        ForEach(feature.registry.filteredCategories) { category in
          Label {
            Text(category.name)
          } icon: {
            CatalogCategoryIconView(category.resolvedIcon)
              .frame(width: 16, height: 16)
          }
          .tag(category.id)
        }
      }
    }
    .listStyle(.sidebar)
    .accessibilityLabel("Catalog menu")
  }

  /// The active tab. Choosing a row opens its tab.
  private var selection: Binding<String?> {
    Binding {
      guard let tab = feature.activeTab else { return nil }
      return tab == CatalogFeature.browseTab ? tab : feature.activeCategory?.id
    } set: { id in
      guard let id else { return }
      feature.selectTab(id == CatalogFeature.browseTab ? nil : id)
    }
  }
}
