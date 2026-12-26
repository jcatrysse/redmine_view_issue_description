# frozen_string_literal: true

require_relative '../test_helper'

# Every request computes the watched-issues clauses itself: the per-request memo
# (WatchedClauseCache) must not carry over from one request to the next. In
# functional tests (no Rails executor around each request) it did, so a page
# counted after a member change cost more queries than the same page before it
# (found by redmine_agile's board query-count tests).
class RequestQueryCountTest < Redmine::ControllerTest
  tests IssuesController
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :queries

  def count_queries
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { yield }
    count
  end

  def list
    get :index, params: { project_id: 'ecookbook', set_filter: 1, status_id: '*' }
    assert_response :success
  end

  test 'the issue list costs the same before and after a member change elsewhere' do
    vid_grant(Role.find_by_name('Developer'), :view_watched_issues)
    @request.session[:user_id] = 3 # dlopper, Developer in ecookbook
    list # warm up
    before = count_queries { list }

    # another user joins another project: nothing the list of user 3 depends on
    Member.create!(principal: User.generate!, project: Project.find('onlinestore'), roles: [Role.find(1)])
    after = count_queries { list }

    assert_equal before, after, "issue list: #{before} queries before, #{after} after the member change"
  end

  test 'issues named in separate notes cost the same as those named in one note' do
    vid_grant(Role.find_by_name('Developer'), :view_issues, :view_watched_issues)
    @request.session[:user_id] = 3
    named = Array.new(6) { Issue.generate!(project_id: 1, tracker_id: 1, author_id: 1) }
    Watcher.create!(watchable: named.last, user_id: 3)
    links = named.map { |issue| "##{issue.id}" }
    one, separate = [[links.join(' '), *Array.new(5, 'text')], links].map do |notes|
      issue = Issue.generate!(project_id: 1, tracker_id: 1, author_id: 1)
      Watcher.create!(watchable: issue, user_id: 3)
      notes.each { |note| Journal.create!(journalized: issue, user_id: 1, notes: "#{note} #99999999999999999999") }
      show = lambda do
        get :show, params: { id: issue.id }
        assert_response :success
        named.each { |other| assert_select "#history a.issue[href='/issues/#{other.id}']", count: other == named.last ? 1 : 0 }
      end
      show.call # warm up
      count_queries(&show)
    end

    assert_equal one, separate, "#{one} queries with one note, #{separate} with separate notes"
  end
end
