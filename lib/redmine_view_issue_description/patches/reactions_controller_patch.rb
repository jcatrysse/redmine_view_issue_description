# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # The reactions to an issue and to its notes stand on its page, and the answer
    # to a new one names who else reacted: refused as the page is.
    module ReactionsControllerPatch
      private

      # before_action after core's set_object and authorize_reactable.
      def vid_authorize_reaction
        issue = @object.is_a?(Journal) ? @object.journalized : @object
        render_403 if issue.is_a?(Issue) && !issue.detail_access_granted?(User.current)
      end
    end
  end
end

# Older versions of core have no reactions
if defined?(ReactionsController) && !(ReactionsController <= RedmineViewIssueDescription::Patches::ReactionsControllerPatch)
  ReactionsController.include(RedmineViewIssueDescription::Patches::ReactionsControllerPatch)
  ReactionsController.before_action :vid_authorize_reaction
end
