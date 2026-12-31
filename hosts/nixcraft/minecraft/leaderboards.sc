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
// Names and titles say what is counted, like 'Obsidian Mined'.
global_sums = {
  'blocks_mined' -> ['Blocks Mined', 'mined', block_list(), 1],
  'blocks_placed' -> ['Blocks Placed', 'used', global_placeable, 1],
  'items_crafted' -> ['Items Crafted', 'crafted', items('.'), 1],
  'items_dropped' -> ['Items Dropped', 'dropped', items('.'), 1],

  // Wading, swimming and climbing are left out on purpose.
  'foot_km' -> ['Distance on Foot (km)', 'custom',
    ['walk_one_cm', 'sprint_one_cm', 'crouch_one_cm'], 100000],
  'underwater_km' -> ['Distance Walked Underwater (km)', 'custom', ['walk_under_water_one_cm'], 100000],
  'boat_km' -> ['Distance by Boat (km)', 'custom', ['boat_one_cm'], 100000],
  'happy_ghast_km' -> ['Distance by Happy Ghast (km)', 'custom', ['happy_ghast_one_cm'], 100000],

  'buttons_placed' -> ['Buttons Placed', 'used', items('_button$'), 1],
  'dirt_placed' -> ['Dirt and Grass Placed', 'used', ['dirt', 'grass_block'], 1],
  'tnt_placed' -> ['TNT Placed', 'used', ['tnt'], 1],
  'saplings_planted' -> ['Saplings Planted', 'used', items('_sapling$'), 1],
  'fires_put_out' -> ['Fires Put Out', 'mined', ['fire', 'soul_fire'], 1],
  'bee_nests_broken' -> ['Bee Nests and Hives Broken', 'mined', ['bee_nest', 'beehive'], 1],
  'lecterns_broken' -> ['Lecterns Broken', 'mined', ['lectern'], 1],

  'rockets_used' -> ['Rockets Used', 'used', ['firework_rocket'], 1],
  'goat_horns_blown' -> ['Goat Horns Blown', 'used', ['goat_horn'], 1],
  'rotten_flesh_eaten' -> ['Rotten Flesh Eaten', 'used', ['rotten_flesh'], 1],
  'stone_tool_uses' -> ['Stone Tool Uses', 'used', items('^stone_(pickaxe|axe|shovel|sword|hoe|spear)$'), 1],
  'gold_tool_uses' -> ['Gold Tool Uses', 'used', items('^golden_(pickaxe|axe|shovel|sword|hoe|spear)$'), 1],
  // Putting one on by right-clicking it counts as using it.
  'elytra_swaps' -> ['Elytra and Chestplate Swaps', 'used', items('(^elytra|_chestplate)$'), 1],

  'poppies_picked_up' -> ['Poppies Picked Up', 'picked_up', ['poppy'], 1],
  'bells_rung' -> ['Bells Rung', 'custom', ['bell_ring'], 1],
  'times_slept' -> ['Times Slept', 'custom', ['sleep_in_bed', 'sleep_in_straw_bed'], 1],
  'times_left' -> ['Times Left the Server', 'custom', ['leave_game'], 1],
  // Counted in tenths of a health point, and a heart is two points.
  'hearts_blocked' -> ['Hearts Blocked by Shield', 'custom', ['damage_blocked_by_shield'], 20]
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

// Boards that are not a plain sum. chat_messages and longest_life exist only on
// the scoreboard: no stat keeps them, so they cannot be recounted.
global_other = {
  'playtime_hours' -> 'Playtime (hours)',
  'deaths_per_100h' -> 'Deaths per 100 Hours',
  'jumps_per_hour' -> 'Jumps per Hour',
  'hearts_lost_per_death' -> 'Hearts Lost per Death',
  // Scores are whole numbers, and per single sleep most would round to zero.
  'beds_per_10_sleeps' -> 'Beds Placed per 10 Sleeps',
  'minutes_since_sleep' -> 'Minutes Since Sleeping',
  'longest_life' -> 'Longest Life (hours)',
  'chat_messages' -> 'Chat Messages Sent'
};
global_beds = items('_bed$');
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
    set_score('deaths_per_100h', name, floor(stat(p, 'custom', 'deaths') * 7200000 / ticks));
    set_score('jumps_per_hour', name, floor(stat(p, 'custom', 'jump') * 72000 / ticks))
  );
  set_score('hearts_lost_per_death', name,
    floor(stat(p, 'custom', 'damage_taken') / 20 / max(1, stat(p, 'custom', 'deaths'))));
  beds = 0;
  for(global_beds, beds += stat(p, 'used', _));
  sleeps = stat(p, 'custom', 'sleep_in_bed') + stat(p, 'custom', 'sleep_in_straw_bed');
  set_score('beds_per_10_sleeps', name, floor(beds * 10 / max(1, sleeps)));
  // Only counts time spent playing.
  set_score('minutes_since_sleep', name, floor(stat(p, 'custom', 'time_since_rest') / 1200));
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
  count = scoreboard('chat_messages', name);
  scoreboard('chat_messages', name, if(count == null, 0, count) + 1);
  null
);

__on_tick() -> if(tick_time() % 1200 == 0,
  for(player('all'), if(!is_bot(_), update_timed(_)))
);
