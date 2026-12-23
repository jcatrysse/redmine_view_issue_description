# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # The preview of an issue text links and embeds the attachments of that
    # issue, so it is refused as the issue page is.
    module PreviewsControllerPatch
      private

      # before_action on issue. An issue the user cannot see is left to core,
      # which previews the text without it.
      def vid_authorize_issue_preview
        return if params[:issue_id].blank?

        issue = Issue.visible.find_by_id(params[:issue_id])
        render_403 if issue && !issue.detail_access_granted?(User.current)
      end
    end
  end
end

unless PreviewsController.ancestors.include?(RedmineViewIssueDescription::Patches::PreviewsControllerPatch)
  PreviewsController.include(RedmineViewIssueDescription::Patches::PreviewsControllerPatch)
  PreviewsController.before_action :vid_authorize_issue_preview, only: [:issue]
end
