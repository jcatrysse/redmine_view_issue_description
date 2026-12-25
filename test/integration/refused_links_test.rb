# frozen_string_literal: true

require_relative '../test_helper'

# The issue page shows no link that ends in a refusal of this plugin.
class RefusedLinksTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  setup do
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    vid_grant(@role, :view_issues, :view_watched_issues)
    @parent = issue('parent')
    @issue = issue('main', parent_issue_id: @parent.id)
    @child = issue('child', parent_issue_id: @issue.id)
    @related = issue('related')
    IssueRelation.create!(issue_from: @issue, issue_to: @related, relation_type: 'relates')
    Watcher.create!(watchable: @issue, user: @dlopper)
    log_user('dlopper', 'foo')
  end

  def issue(name, attributes = {})
    Issue.generate!({ project_id: 1, tracker_id: 1, author_id: 1, subject: "Vidlink #{name}" }.merge(attributes))
  end

  def show
    get "/issues/#{@issue.id}"
    assert_response :success
  end

  def assert_issue_links(count)
    { 'div.subject' => @parent, '#issue_tree td.subject' => @child, '#relations td.subject' => @related }.each do |place, other|
      assert_select place, text: /##{other.id}: #{Regexp.escape(other.subject)}/
      assert_select "#{place} a[href='/issues/#{other.id}']", count: count
    end
  end

  test 'an issue the user may not open has no link, one they may open has' do
    show
    assert_issue_links(0)

    [@parent, @child, @related].each { |other| Watcher.create!(watchable: other, user: @dlopper) }
    show
    assert_issue_links(1)
  end

  test 'Previous and Next only lead to an issue the user may open' do
    before, middle, after = %w[before middle after].map { |name| issue(name) }
    Watcher.create!(watchable: middle, user: @dlopper)
    list = { set_filter: 1, sort: 'id', f: ['issue_id'], op: { issue_id: '=' },
             v: { issue_id: ["#{before.id},#{middle.id},#{after.id}"] } }
    get '/projects/ecookbook/issues', params: list
    get "/issues/#{middle.id}"
    assert_select '.next-prev-links a[href="/issues/%d"]' % before.id, count: 0
    assert_select '.next-prev-links a[href="/issues/%d"]' % after.id, count: 0

    Watcher.create!(watchable: after, user: @dlopper)
    get "/issues/#{middle.id}"
    assert_select '.next-prev-links li.previous span', count: 1
    assert_select '.next-prev-links li.next a[href="/issues/%d"]' % after.id, count: 1
  end

  test 'the age links to the activity only with view_activities' do
    show
    assert_select 'p.author abbr[title]', minimum: 1
    assert_select 'p.author a[href*="/activity"]', count: 0

    vid_grant(@role, :view_activities)
    show
    assert_select 'p.author a[href^="/projects/ecookbook/activity"]', minimum: 1
  end
end
