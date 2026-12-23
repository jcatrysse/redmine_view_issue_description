# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # redmine_contacts_helpdesk shows the stored email of a ticket or reply on a
    # page of its own, which checks the issue but not the attachment.
    module HelpdeskEmailPreviewPatch
      private

      # before_action on show, after helpdesk's find_attachment: 404 as there.
      def vid_authorize_message
        render_404 unless @attachment.visible?
      end
    end
  end
end

if defined?(HelpdeskEmailPreviewController) &&
   !HelpdeskEmailPreviewController.ancestors.include?(RedmineViewIssueDescription::Patches::HelpdeskEmailPreviewPatch)
  HelpdeskEmailPreviewController.include(RedmineViewIssueDescription::Patches::HelpdeskEmailPreviewPatch)
  HelpdeskEmailPreviewController.before_action :vid_authorize_message, only: [:show]
end
