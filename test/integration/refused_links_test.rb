# frozen_string_literal: true

require_relative '../test_helper'

# The issue page, the issue lists and texts show no link that ends in a refusal
# of this plugin.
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

  test 'the issue list links the number and subject only of an issue the user may open' do
    ['/projects/ecookbook/issues', '/issues'].each do |path|
      get path, params: { set_filter: 1, c: %w[id subject], sort: 'id:desc' }
      assert_select "tr#issue-#{@related.id} td.id", text: @related.id.to_s
      assert_select "tr#issue-#{@related.id} td.subject", text: 'Vidlink related'
      assert_select "tr#issue-#{@related.id} a[href='/issues/#{@related.id}']", count: 0
      assert_select "tr#issue-#{@issue.id} a[href='/issues/#{@issue.id}']", count: 2
    end
  end

  test 'special characters in a subject show as typed' do
    @related.update_column(:subject, 'A & B <x> "q"')
    @parent.update_column(:subject, 'P & Q')
    show
    assert_includes response.body, "Bug ##{@related.id}: A &amp; B &lt;x&gt; &quot;q&quot;"
    assert_includes response.body, "Bug ##{@parent.id}: P &amp; Q"
    get '/issues', params: { set_filter: 1, c: %w[id subject], sort: 'id:desc' }
    assert_select "tr#issue-#{@related.id} td.subject", html: 'A &amp; B &lt;x&gt; "q"'
    assert_not_includes response.body, '&amp;amp;'
  end

  test 'a text links only to an issue the user may open' do
    text = [@related, @issue].map { |i| "* ##{i.id}, ###{i.id}, ##{i.id}#note-1, {{issue(#{i.id})}}" }.join("\n")
    @issue.update_column(:description, text)
    show
    link = 'div.description li a[href^="/issues/%d"]'
    assert_select link % @related.id, count: 0
    assert_select link % @issue.id, count: 4
    assert_select 'div.description li', text: "##{@related.id}, Bug ##{@related.id}: Vidlink related, " \
                                              "##{@related.id}#note-1, Bug ##{@related.id}: Vidlink related"

    Watcher.create!(watchable: @related, user: @dlopper)
    show
    assert_select link % @related.id, count: 4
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
