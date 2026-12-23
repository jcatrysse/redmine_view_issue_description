# frozen_string_literal: true

require_relative '../test_helper'

# The card of redmine_agile shows the last comment of an issue only to who may
# open it (tested where redmine_agile is installed).
if Redmine::Plugin.installed?(:redmine_agile)
  class AgileLastCommentTest < Redmine::IntegrationTest
    include RedmineViewIssueDescription::TestHelper

    fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
             :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
             :issues, :enumerations, :workflows

    setup do
      @project = Project.find('ecookbook')
      @project.enable_module!(:agile)
      @dlopper = User.find_by_login('dlopper')
      @role = Role.find_by_name('Developer') # dlopper
      vid_grant(@role, :view_agile_queries, :edit_issues, :add_issue_notes)
      @other = issue_with_comment('Vidcard other comment')
      @assigned = issue_with_comment('Vidcard assigned comment', assigned_to: @dlopper)
      log_user('dlopper', 'foo')
    end

    def issue_with_comment(notes, attributes = {})
      issue = Issue.generate!({ project: @project, tracker: Tracker.find(1), author: User.find(1) }.merge(attributes))
      Journal.create!(journalized: issue, user: User.find(1), notes: notes)
      issue
    end

    def comments
      get '/projects/ecookbook/agile/board', params: { set_filter: 1, c: %w[tracker last_comment] }
      assert_response :success
      [@other, @assigned].map do |issue|
        card = css_select(".issue-card[data-id='#{issue.id}']")
        assert_equal 1, card.size
        card.css('.last-comment').text.strip
      end
    end

    test 'only the card of an issue the user may open shows its last comment' do
      assert_equal ['', 'Vidcard assigned comment'], comments
    end

    test 'every card shows its last comment with view_issue_description' do
      vid_grant(@role, :view_issue_description)

      assert_equal ['Vidcard other comment', 'Vidcard assigned comment'], comments
    end

    test 'the card sent back after a quick comment follows the same rule' do
      cards = [@other, @assigned].map do |issue|
        put '/agile/board', params: { id: issue.id, issue: { notes: "Vidcard quick #{issue.id}" } }
        assert_response :success
        response.body
      end

      assert_not_includes cards.first, 'last-comment'
      assert_includes cards.last, "Vidcard quick #{@assigned.id}"
    end

    test 'the check costs no query per card' do
      User.current = @dlopper
      vid_grant(@role, :view_watched_issues)
      count_queries = lambda do
        query = AgileQuery.new(name: '_', project: @project, column_names: %w[last_comment])
        issues = query.issues.to_a
        queries = 0
        counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
        ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
          comments = issues.filter_map { |issue| query.issue_last_comment(issue)&.notes }
          assert_includes comments, 'Vidcard assigned comment'
          assert_not_includes comments, 'Vidcard other comment'
        end
        queries
      end
      count_queries.call # warm up
      before = count_queries.call
      6.times { |n| issue_with_comment("Vidcard more #{n}") }

      assert_equal before, count_queries.call
    end
  end
end
