# frozen_string_literal: true

require_relative '../test_helper'

# The card of redmine_agile shows the last image of an issue only to who gets
# its attachments (tested where redmine_agile is installed).
if Redmine::Plugin.installed?(:redmine_agile)
  class AgileCardThumbnailTest < Redmine::IntegrationTest
    include RedmineViewIssueDescription::TestHelper

    fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
             :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
             :issues, :enumerations

    setup do
      set_tmp_attachments_directory
      @project = Project.find('ecookbook')
      @project.enable_module!(:agile)
      @role = Role.find_by_name('Developer') # dlopper
      vid_grant(@role, :view_agile_queries)
      issue = { project: @project, tracker: Tracker.find(1), author: User.find(1) }
      @other = Issue.generate!(issue)
      @assigned = Issue.generate!(issue.merge(assigned_to: User.find_by_login('dlopper')))
      [@other, @assigned].each do |container|
        Attachment.create!(container: container, author: User.find(1), filename: 'scan.png', content_type: 'image/png',
                           file: uploaded_test_file('2010/11/101123161450_testfile_1.png', 'image/png'))
      end
      log_user('dlopper', 'foo')
    end

    def cards_with_image
      get '/projects/ecookbook/agile/board', params: { set_filter: 1, c: %w[tracker thumbnails] }
      assert_response :success
      cards = [@other, @assigned].map { |issue| css_select(".issue-card[data-id='#{issue.id}']") }
      assert_equal [1, 1], cards.map(&:size)
      cards.map { |card| card.css('div.thumbnail').size }
    end

    test 'only the card of an issue the user may open shows its image' do
      assert_equal [0, 1], cards_with_image
    end

    test 'every card shows its image with view_issue_description' do
      vid_grant(@role, :view_issue_description)

      assert_equal [1, 1], cards_with_image
    end
  end
end
