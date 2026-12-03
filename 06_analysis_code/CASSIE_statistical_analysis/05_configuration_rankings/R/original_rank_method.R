# CASSIE Excerpt documenting original within case rank allocation.
# Status: Reference excerpt requiring original analysis objects.

ranked_scores <- ungroup(mutate(group_by(scores, vignette), midrank = rank(-weighted_100, ties.method = "average"), 
    rank_points = 6 - midrank, first_place = abs(weighted_100 - max(weighted_100)) < 1e-10, first_tie_size = sum(first_place), 
    sole_first = first_place & first_tie_size == 1, tied_first = first_place & first_tie_size > 1, fractional_first_credit = ifelse(first_place, 
        1/first_tie_size, 0)))

rank_positions <- mutate(unnest_longer(select(ungroup(mutate(rowwise(ungroup(mutate(group_by(ranked_scores, 
    vignette, weighted_100), tie_size = n(), first_occupied_rank = as.integer(first(midrank) - (first(tie_size) - 
    1)/2)))), positions = list(seq.int(first_occupied_rank, length.out = tie_size)))), vignette, condition, 
    tie_size, positions), positions, values_to = "rank"), rank = as.integer(rank), fractional_frequency = 1/tie_size)

rank_frequencies <- complete(summarise(group_by(rank_positions, condition, rank), frequency = sum(fractional_frequency), 
    .groups = "drop"), condition = factor(condition_order, levels = condition_order), rank = 1:5, fill = list(frequency = 0))

rank_summary <- summarise(group_by(ranked_scores, condition), sole_first = sum(sole_first), tied_first = sum(tied_first), 
    any_first = sum(first_place), percent_any_first = 100 * mean(first_place), fractional_first_credit = sum(fractional_first_credit), 
    total_rank_points = sum(rank_points), mean_rank = mean(midrank), median_rank = median(midrank), minimum_rank = min(midrank), 
    maximum_rank = max(midrank), .groups = "drop")
