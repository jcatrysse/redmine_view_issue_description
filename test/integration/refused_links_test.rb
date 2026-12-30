# frozen_string_literal: true

require_relative '../test_helper'

# No page of core shows a link that ends in a refusal of this plugin.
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

  # As redmine_issue_field_visibility does while a list is shown
  test 'the assignee opens the issue from the list where that field is hidden from them' do
    Issue.where(id: @related.id).update_all(assigned_to_id: @dlopper.id)
    Issue.any_instance.stubs(:assigned_to).returns(nil)
    Issue.any_instance.stubs(:assigned_to_id).returns(nil)

    assert_equal [@related.id], Issue.vid_openable_ids([@parent.reload, @related.reload], @dlopper)
    assert @related.detail_access_granted?(@dlopper)
    get '/projects/ecookbook/issues', params: { set_filter: 1, c: ['subject'] }
    assert_response :success
    assert_select "tr#issue-#{@related.id} td.subject a[href='/issues/#{@related.id}']"
    assert_select "tr#issue-#{@parent.id} td.subject", text: @parent.subject
    assert_select "tr#issue-#{@parent.id} td.subject a", count: 0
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

  def assert_link_only_to_openable(place, refused: @related, opened: @issue)
    assert_response :success
    assert_select place, text: /#{Regexp.escape(refused.subject)}/
    assert_select "#{place} a[href^='/issues/#{refused.id}']", count: 0
    assert_select "#{place} a[href^='/issues/#{opened.id}']", minimum: 1
  end

  test 'the search results link only to an issue the user may open' do
    @related.update_column(:subject, 'Vidlink A & B <x>')
    get '/search', params: { q: 'Vidlink', issues: 1 }
    assert_link_only_to_openable('#search-results dt')
    # One element: loose text would lose the spaces around the highlighted word.
    assert_select '#search-results dt > span', text: "Bug ##{@related.id} (New): Vidlink A & B <x>"
    assert_not_includes response.body, '&amp;amp;'

    Watcher.create!(watchable: @related, user: @dlopper)
    get '/search', params: { q: 'Vidlink', issues: 1 }
    assert_select "#search-results dt a[href='/issues/#{@related.id}']"
  end

  test 'the activity links only to an issue the user may open' do
    vid_grant(@role, :view_activities)
    [@related, @issue].each { |i| Journal.create!(journalized: i, user_id: 1, notes: 'Vidlink note') }
    get '/projects/ecookbook/activity', params: { show_issues: 1 }
    assert_link_only_to_openable('#activity dt.issue')
    assert_link_only_to_openable('#activity dt.issue-note')
  end

  def context_menu(*issues)
    get '/issues/context_menu', params: { ids: issues.map(&:id), back_url: '/issues' }
    assert_response :success
  end

  test 'the context menu disables Edit and Copy of an issue the user may not open' do
    vid_grant(@role, :edit_issues, :copy_issues)
    context_menu(@related)
    %w[a.icon-edit a.icon-copy].each { |item| assert_select "#{item}.disabled[href='#']", count: 1 }
    assert_select "a[href*='/issues/#{@related.id}/edit'], a[href$='/issues/#{@related.id}/copy']", count: 0

    context_menu(@issue)
    assert_select "a.icon-edit:not(.disabled)[href='/issues/#{@issue.id}/edit']", count: 1
    assert_select "a.icon-copy:not(.disabled)[href='/projects/ecookbook/issues/#{@issue.id}/copy']", count: 1
  end

  test 'for several issues the context menu keeps bulk edit and disables a copy that is refused' do
    vid_grant(@role, :edit_issues, :copy_issues)
    Watcher.create!(watchable: @parent, user: @dlopper)
    context_menu(@issue, @related)
    assert_select 'a.icon-edit:not(.disabled)[href^="/issues/bulk_edit"]', count: 1
    assert_select "a.icon-copy.disabled[href='#']", count: 1

    context_menu(@issue, @parent)
    assert_select 'a.icon-copy:not(.disabled)[href*="copy=1"]', count: 1
  end

  # The changes the menu offers: those of core for one issue go to its page.
  def offered_changes
    css_select('a[data-method="patch"]:not(.disabled)').pluck('href')
  end

  def offered_assignees
    offered_changes.filter_map { |href| Rack::Utils.parse_nested_query(URI(href).query).dig('issue', 'assigned_to_id') }.uniq
  end

  test 'the context menu offers no change of an issue whose page refuses it' do
    vid_grant(@role, :edit_issues)
    context_menu(@related)
    assert_empty offered_changes
    assert_select 'a.submenu', text: 'Priority'
    patch "/issues/#{@related.id}", params: { issue: { priority_id: 6 } }
    assert_response :forbidden

    context_menu(@issue)
    assert_operator offered_changes.size, :>, 5
    offered_changes.each do |href|
      patch href
      assert_response :redirect, href
    end
  end

  test 'for several issues the context menu does not offer to assign them to the user or their group' do
    vid_grant(@role, :edit_issues)
    group = Group.generate!(name: 'Vidlink group')
    group.users << @dlopper
    Member.create!(project_id: 1, principal: group, roles: [@role])
    own = [@dlopper.id, group.id].map(&:to_s)
    openable = Issue.generate!(project_id: 1, tracker_id: 1, assigned_to: @dlopper)
    with_settings issue_group_assignment: '1' do
      context_menu(@issue, openable)
      assert_equal own, own & offered_assignees

      context_menu(@issue, @related)
      assert_includes offered_assignees, '2'
      assert_empty own & offered_assignees
      assert_select 'a.disabled', text: '<< me >>', count: 1
      own.each do |id|
        patch '/issues/bulk_update', params: { ids: [@issue.id, @related.id], issue: { assigned_to_id: id } }
        assert_response :forbidden
      end
      patch '/issues/bulk_update', params: { ids: [@issue.id, @related.id], issue: { assigned_to_id: '2' } }
      assert_response :redirect
    end
  end

  test 'for several issues every change the context menu offers succeeds' do
    vid_grant(@role, :edit_issues, :view_issue_description)
    @role.permissions_tracker_ids = { 'view_issue_description' => ['2'] }
    @role.permissions_all_trackers = { 'view_issue_description' => '0' }
    @role.save!
    Version.create!(project_id: 1, name: 'Vidlink version')
    openable = issue('openable', tracker_id: 2)
    ids = [openable.id, @related.id]

    context_menu(openable, @related)
    offered = offered_changes
    trackers = css_select('a[data-method="patch"][href*="tracker_id"]:not(.disabled)').map(&:text)
    assert_equal ['Bug', 'Support request'], trackers
    assert_select 'a.disabled', text: 'Feature request', count: 1
    patch '/issues/bulk_update', params: { ids: ids, issue: { tracker_id: 2 } }
    assert_response :forbidden

    assert_operator offered.size, :>, 10
    offered.each do |href|
      patch href
      assert_response :redirect, href
      assert_nil flash[:error], href
      assert_not @related.reload.detail_access_granted?(User.find(@dlopper.id)), href
      openable.reload.update_columns(tracker_id: 2, assigned_to_id: nil)
    end
  end

  test 'the context menu offers to watch only when that is allowed' do
    openable = Issue.generate!(project_id: 1, tracker_id: 1, assigned_to: @dlopper)
    [[@related], [openable, @related]].each do |issues|
      context_menu(*issues)
      assert_select 'a.disabled[href="#"]', text: 'Watch', count: 1
      assert_select 'a[href*="/watchers/watch"]', count: 0
    end
    post '/watchers/watch', params: { object_type: 'issue', object_id: @related.id }, xhr: true
    assert_response :forbidden

    context_menu(@issue, @related)
    assert_select 'a[data-method="delete"][href*="/watchers/watch"]', text: 'Unwatch', count: 1
    context_menu(openable)
    post css_select('a[data-method="post"][href*="/watchers/watch"]').first['href'], xhr: true
    assert_response :success
  end

  test 'Gantt and calendar link only to an issue the user may open' do
    vid_grant(@role, :view_gantt, :view_calendar)
    Issue.where(id: [@related.id, @issue.id]).update_all(start_date: Date.today, due_date: Date.today)
    get '/projects/ecookbook/issues/gantt'
    assert_link_only_to_openable('.gantt_subjects')
    assert_link_only_to_openable('#gantt_area .tooltip')
    get '/projects/ecookbook/issues/calendar'
    assert_link_only_to_openable('ul.cal')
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
