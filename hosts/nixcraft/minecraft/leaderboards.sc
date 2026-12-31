// Live leaderboards, as a Carpet (Scarpet) app. It is not deployed by Nix:
// `just leaderboards` copies it to world/scripts and reloads it, so changing a
// board needs neither a rebuild nor a server restart. Carpet loads it again by
// itself whenever the server starts.
//
// Every score is recounted from the player's own stats when they join, and
// moved by Carpet's stat events while they play. Most boards are a sum of
// stats, so adding one is a line in global_sums. The rest are in
// update_timed() and __on_player_message().

__config() -> {'scope' -> 'global', 'stay_loaded' -> true};

// Items matching a pattern. Air is no real item, but does show up in stats.
items(pattern) -> filter(item_list(), _ != 'air' && (_ ~ pattern) != null);

// There is no "placed" stat, only "used" per item, which for a block's item
// means placing it. The items added here have a different name than their
// block. Carrots, potatoes and berries are left out: eating one counts as using
// it. The wheat block is only ever placed as seeds.
//
// Only real items may be listed: statistic() answers for a block without an
// item (wall_torch, say) with the count for air, once per such block.
global_all_items = {};
for(items('.'), global_all_items:_ = true);
global_placeable = filter(block_list(), has(global_all_items, _) && _ != 'wheat');
put(global_placeable, null,
  ['redstone', 'string', 'cocoa_beans', 'wheat_seeds', 'beetroot_seeds',
   'melon_seeds', 'pumpkin_seeds', 'torchflower_seeds', 'pitcher_pod'],
  'extend');

// objective -> [title, stat category, stats to add up, divisor]
global_sums = {
  'blocks_mined' -> ['Blocks Mined', 'mined', block_list(), 1],
  'blocks_placed' -> ['Blocks Placed', 'used', global_placeable, 1],
  // Wading, swimming and climbing are left out on purpose.
  'foot_km' -> ['Distance on Foot (km)', 'custom',
    ['walk_one_cm', 'sprint_one_cm', 'crouch_one_cm'], 100000],
  'litterbug' -> ['Litterbug (items dropped)', 'dropped', items('.'), 1],
  'rage_quits' -> ['Rage Quits', 'custom', ['leave_game'], 1],
  'button_masher' -> ['Button Masher (buttons placed)', 'used', items('_button$'), 1],
  'firefighter' -> ['Firefighter (fires put out)', 'mined', ['fire', 'soul_fire'], 1],
  'dirt_goblin' -> ['Dirt Goblin (dirt placed)', 'used', ['dirt', 'grass_block'], 1],
  'desperate_times' -> ['Desperate Times (rotten flesh eaten)', 'used', ['rotten_flesh'], 1],
  'toot_toot' -> ['Toot Toot (goat horns blown)', 'used', ['goat_horn'], 1],
  'items_crafted' -> ['Items Crafted', 'crafted', items('.'), 1],
  'rocket_fuel' -> ['Rocket Fuel (rockets used)', 'used', ['firework_rocket'], 1],
  'demolition' -> ['Demolition (TNT placed)', 'used', ['tnt'], 1],
  'lumberjack_jr' -> ['Lumberjack Jr. (saplings planted)', 'used', items('_sapling$'), 1],
  'good_nights_sleep' -> ['Good Night\'s Sleep', 'custom', ['sleep_in_bed', 'sleep_in_straw_bed'], 1],
  // Counted in tenths of a health point, and a heart is two points.
  'human_shield' -> ['Human Shield (hearts blocked)', 'custom', ['damage_blocked_by_shield'], 20]
};

// Blocks with their own <block>_mined and <block>_placed boards.
global_blocks = {
  'obsidian' -> 'Obsidian',
  'blue_ice' -> 'Blue Ice'
};
for(pairs(global_blocks),
  [block, title] = _;
  global_sums:(block + '_mined') = [title + ' Mined', 'mined', [block], 1];
  global_sums:(block + '_placed') = [title + ' Placed', 'used', [block], 1]
);

// Boards that are not a plain sum. yapper and longest_life exist only on the
// scoreboard: no stat keeps them, so they cannot be recounted.
global_other = {
  'playtime_hours' -> 'Playtime (hours)',
  'clumsiness' -> 'Clumsiness (deaths per 100h)',
  'cant_sit_still' -> 'Can\'t Sit Still (jumps per hour)',
  'longest_life' -> 'Longest Life (hours)',
  'yapper' -> 'Yapper (chat messages)'
};
global_boards = [...keys(global_sums), ...keys(global_other)];

// 'category/stat' -> the sums it belongs to, so an event only does a lookup.
global_index = {};
for(pairs(global_sums),
  [board, spec] = _;
  for(spec:2,
    entry = spec:1 + '/' + _;
    if(!has(global_index, entry), global_index:entry = []);
    global_index:entry += board
  )
);

// Exact 'board/name' totals of online players, before the divisor.
global_totals = {};

// Bots spawned with /player. A player's own /player shadow still counts.
is_bot(p) -> (p ~ 'player_type') == 'fake';

stat(p, category, entry) -> (
  value = statistic(p, category, entry);
  if(value == null, 0, value)
);

set_score(board, name, value) ->
  if(scoreboard(board, name) != value, scoreboard(board, name, value));

show_total(board, name) ->
  set_score(board, name, floor(global_totals:(board + '/' + name) / global_sums:board:3));

// Scores belong to names, not accounts, so remember each account's last name and
// move the scores over after a rename.
global_names = read_file('names', 'json');
if(global_names == null, global_names = {});

remember(uuid, name) -> (
  old = global_names:uuid;
  if(old != name,
    if(old != null, for(global_boards,
      score = scoreboard(_, old);
      if(score != null, scoreboard(_, name, score); scoreboard(_, old, null))
    ));
    global_names:uuid = name;
    write_file('names', 'json', global_names)
  )
);

// Scores that change with time: Carpet sends no stat events for play time.
update_timed(p) -> (
  name = p ~ 'command_name';
  ticks = stat(p, 'custom', 'play_time');
  set_score('playtime_hours', name, floor(ticks / 72000));
  // The first hour would give silly numbers.
  if(ticks >= 72000,
    set_score('clumsiness', name, floor(stat(p, 'custom', 'deaths') * 7200000 / ticks));
    set_score('cant_sit_still', name, floor(stat(p, 'custom', 'jump') * 72000 / ticks))
  );
  life = floor(stat(p, 'custom', 'time_since_death') / 72000);
  best = scoreboard('longest_life', name);
  if(best == null || life > best, scoreboard('longest_life', name, life))
);

recount(p) -> (
  name = p ~ 'command_name';
  remember(p ~ 'uuid', name);
  for(pairs(global_sums),
    [board, spec] = _;
    category = spec:1;
    total = 0;
    for(spec:2, total += stat(p, category, _));
    global_totals:(board + '/' + name) = total;
    show_total(board, name)
  );
  update_timed(p)
);

__on_start() -> (
  existing = scoreboard();
  add_board(board, title, outer(existing)) -> (
    if((existing ~ board) == null, scoreboard_add(board));
    scoreboard_property(board, 'display_name', title)
  );
  for(pairs(global_sums), add_board(_:0, _:1:0));
  for(pairs(global_other), add_board(_:0, _:1));
  for(player('all'), if(!is_bot(_), recount(_)))
);

__on_player_connects(p) -> if(!is_bot(p), recount(p));

__on_statistic(p, category, event, value) -> (
  boards = global_index:(category + '/' + event);
  if(boards != null && !is_bot(p),
    name = p ~ 'command_name';
    for(boards,
      key = _ + '/' + name;
      if(has(global_totals, key),
        global_totals:key += value;
        show_total(_, name)
      )
    )
  )
);

__on_player_message(p, message) -> if(!is_bot(p),
  name = p ~ 'command_name';
  count = scoreboard('yapper', name);
  scoreboard('yapper', name, if(count == null, 0, count) + 1);
  null
);

__on_tick() -> if(tick_time() % 1200 == 0,
  for(player('all'), if(!is_bot(_), update_timed(_)))
);
