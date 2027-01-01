# frozen_string_literal: true

require_relative '../test_helper'

# The filter on the description of the issue list, its exports and its API, and of
# the board of redmine_agile: it reads the description only of the issues the user
# may open, so an issue that is closed to the user is in none of those lists.
class DescriptionFilterTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  # Operator and value: what the description of both issues of this test matches
  MATCHES = { '~' => 'vidword', '*~' => 'vidword elsewhere', '!~' => 'elsewhere', '^' => 'start', '$' => 'finish', '*' => '' }.freeze
  # and what it does not match
  MISSES = { '~' => 'elsewhere', '*~' => 'elsewhere', '!~' => 'vidword', '^' => 'finish', '$' => 'start', '!*' => '' }.freeze

  setup do
    Setting.rest_api_enabled = '1'
    @project = Project.find('ecookbook')
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    vid_grant(@role, :view_issues)
    @closed_to_user = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1), subject: 'Vidfilter closed',
                                      description: 'start vidword finish')
    @assigned = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1), subject: 'Vidfilter assigned',
                                assigned_to: @dlopper, description: 'start vidword finish')
    log_user('dlopper', 'foo')
  end

  def filter(operator, value)
    { set_filter: 1, f: ['description'], op: { description: operator }, v: { description: [value] }, c: ['subject'] }
  end

  def listed(operator, value, path = '/projects/ecookbook/issues')
    get path, params: filter(operator, value).merge(per_page: 100)
    assert_response :success
    [@closed_to_user, @assigned].select { |issue| response.body.include?(issue.subject) }
  end

  test 'with every operator an issue the user may not open is not in the list' do
    MATCHES.each { |operator, value| assert_equal [@assigned], listed(operator, value), "#{operator} #{value}" }
    MISSES.each { |operator, value| assert_empty listed(operator, value), "#{operator} #{value}" }
    assert_equal [@assigned], listed('~', 'vidword', '/issues')

    get '/projects/ecookbook/issues', params: { set_filter: 1, c: ['subject'], per_page: 100 }
    assert_includes response.body, 'Vidfilter closed'
  end

  test 'nothing changes for who may open every issue' do
    vid_grant(@role, :view_issue_description)
    member = [MATCHES, MISSES].map { |filters| filters.map { |operator, value| listed(operator, value) } }
    reset!
    log_user('admin', 'admin')
    administrator = [MATCHES, MISSES].map { |filters| filters.map { |operator, value| listed(operator, value) } }
    [member, administrator].each do |found|
      assert_equal [[[@closed_to_user, @assigned]] * 6, [[]] * 6], found
    end
  end

  test 'a watcher finds the issue that watching opens' do
    vid_grant(@role, :view_watched_issues)
    Watcher.create!(watchable: @closed_to_user, user: @dlopper)
    assert_equal [@closed_to_user, @assigned], listed('~', 'vidword')
  end

  test 'the exports and the API follow the list' do
    ids = { 'json' => ->(body) { JSON.parse(body)['issues'].pluck('id') },
            'xml' => ->(body) { Nokogiri::XML(body).xpath('/issues/issue/id').map { |id| id.text.to_i } },
            'csv' => ->(body) { body.lines.drop(1).map(&:to_i) },
            'atom' => ->(body) { body.scan(%r{<id>[^<]*/issues/(\d+)}).flatten.map(&:to_i) } }
    requests = [filter('~', 'vidword'), { set_filter: 1, description: '~vidword' }, filter('!~', 'elsewhere'), { set_filter: 1, description: '!~elsewhere' }]
    check = lambda do |*shown, absent: []|
      requests.each do |params|
        ids.each do |format, read|
          get "/projects/ecookbook/issues.#{format}", params: params.merge(limit: 100), headers: credentials('dlopper', 'foo')
          assert_response :success
          found = read.call(response.body)
          assert_empty shown.map(&:id) - found, "#{format} #{params}"
          assert_empty absent.map(&:id) & found, "#{format} #{params}"
        end
      end
      get '/projects/ecookbook/issues.json', params: requests.first, headers: credentials('dlopper', 'foo')
      assert_equal shown.size, JSON.parse(response.body)['total_count']
      Redmine::Export::PDF::ITCPDF.any_instance.stubs(:output).returns('pdf')
      get '/projects/ecookbook/issues.pdf', params: requests.first
      assert_response :success
      assert_equal shown.map(&:id).sort, controller.instance_variable_get(:@issues).map(&:id).sort
    end
    check.call(@assigned, absent: [@closed_to_user])
    vid_grant(@role, :view_issue_description)
    check.call(@assigned, @closed_to_user)
  end

  # Redmine reads no session for .json and .xml: such a request is one of a visitor, whoever is logged in
  test 'the API answers a session as it answers a visitor, a key and a password as the user' do
    found = lambda do |format, params: filter('~', 'vidword'), headers: {}|
      get "/projects/ecookbook/issues.#{format}", params: params.merge(limit: 100), headers: headers
      assert_response :success
      [@closed_to_user, @assigned].select { |issue| response.body.include?(issue.subject) }
    end
    member = [credentials('dlopper', 'foo'), { 'X-Redmine-API-Key' => @dlopper.api_key }]
    visitor = Role.anonymous
    visitor.remove_permission!(:view_issue_description, :view_watched_issues)
    vid_grant(visitor, :view_issues)
    %w[json xml].each do |format|
      assert_empty found.call(format), format
      assert_equal [@closed_to_user, @assigned], found.call(format, params: { set_filter: 1 }), format
      member.each { |headers| assert_equal [@assigned], found.call(format, headers: headers), format }
    end
    vid_grant(visitor, :view_issue_description)
    %w[json xml].each { |format| assert_equal [@closed_to_user, @assigned], found.call(format), format }
  end

  if Redmine::Plugin.installed?(:redmine_agile)
    test 'the board of redmine_agile follows the list' do
      @project.enable_module!(:agile)
      vid_grant(@role, :view_agile_queries)
      board = lambda do |operator, value|
        get '/projects/ecookbook/agile/board', params: filter(operator, value).merge(sprints_enabled: 0)
        assert_response :success
        css_select('.issue-card').pluck('data-id').map(&:to_i) & [@closed_to_user.id, @assigned.id]
      end
      MATCHES.each { |operator, value| assert_equal [@assigned.id], board.call(operator, value), operator }
      MISSES.each { |operator, value| assert_empty board.call(operator, value), operator }
      vid_grant(@role, :view_issue_description)
      assert_equal [@closed_to_user.id, @assigned.id], board.call('~', 'vidword').sort
    end
  end
end
