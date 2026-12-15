/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The pages and kinds of the Config section of the sidebar, from config maps to admission
/// policy bindings.
@MainActor
enum ConfigResources {
  static var registrations: [ClusterResourceRegistration] {
    [
      ConfigMapsResources.registrations,
      SecretsResources.registrations,
      ResourceQuotasResources.registrations,
      LimitRangesResources.registrations,
      HorizontalPodAutoscalersResources.registrations,
      VerticalPodAutoscalersResources.registrations,
      PodDisruptionBudgetsResources.registrations,
      PriorityClassesResources.registrations,
      RuntimeClassesResources.registrations,
      LeasesResources.registrations,
      MutatingWebhookConfigurationsResources.registrations,
      ValidatingWebhookConfigurationsResources.registrations,
      ValidatingAdmissionPoliciesResources.registrations,
      ValidatingAdmissionPolicyBindingsResources.registrations,
      MutatingAdmissionPoliciesResources.registrations,
      MutatingAdmissionPolicyBindingsResources.registrations,
    ].flatMap { $0 }
  }
}
