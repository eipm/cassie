# CASSIE Weighted composites Friedman contrasts rankings and mixed model sensitivity.
# Status: Original decimal score contrasts superseded by 04_score_sensitivity.

required_packages <- c("readxl", "dplyr", "tidyr", "ggplot2", "stringr", "tibble", "lme4", "emmeans", 
    "scales")

missing_packages <- required_packages[!vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)]

if (length(missing_packages)) {
    stop("Missing required R packages: ", paste(missing_packages, collapse = ", "))
}

suppressPackageStartupMessages({
    library(readxl)
    library(dplyr)
    library(tidyr)
    library(ggplot2)
    library(stringr)
    library(tibble)
    library(lme4)
    library(emmeans)
    library(scales)
})

options(width = 140, contrasts = c("contr.treatment", "contr.poly"))

if (!exists("project_dir", inherits = FALSE)) project_dir <- normalizePath(".", mustWork = TRUE)

score_path <- normalizePath(file.path(project_dir, "data", "cpp_eval_results.xlsx"), mustWork = TRUE)

weight_path <- normalizePath(file.path(project_dir, "CPP_rubric_weights_BLINDED_RJ.xlsx"), mustWork = TRUE)

output_dir <- file.path(project_dir, "outputs", "weighted_analysis")

table_dir <- file.path(output_dir, "tables")

figure_dir <- file.path(output_dir, "figures")

dir.create(table_dir, recursive = TRUE, showWarnings = FALSE)

dir.create(figure_dir, recursive = TRUE, showWarnings = FALSE)

write_csv <- function(x, path) write.csv(as.data.frame(x), path, row.names = FALSE, na = "")

write_lines <- function(x, path) writeLines(enc2utf8(x), con = path, useBytes = TRUE)

fmt <- function(x, digits = 2) ifelse(is.na(x), "NA", formatC(x, format = "f", digits = digits))

fmt_p <- function(x) ifelse(is.na(x), "NA", ifelse(x < 0.001, "<0.001", formatC(x, format = "f", digits = 3)))

md_table <- function(x) {
    x <- as.data.frame(x, stringsAsFactors = FALSE)
    clean <- function(z) {
        z <- ifelse(is.na(z), "NA", as.character(z))
        z <- gsub("\\|", "\\\\|", z)
        gsub("\n", "<br>", z, fixed = TRUE)
    }
    x[] <- lapply(x, clean)
    paste(c(paste0("| ", paste(names(x), collapse = " | "), " |"), paste0("| ", paste(rep("---", ncol(x)), 
        collapse = " | "), " |"), apply(x, 1, function(z) paste0("| ", paste(z, collapse = " | "), " |"))), 
        collapse = "\n")
}

condition_map <- c(NoScaffold = "No Scaffold", Basic = "Basic Prompt", Advanced = "Advanced System Prompt", 
    MCP = "Advanced System Prompt + MCP", RAG = "Advanced System Prompt + RAG")

condition_order <- unname(condition_map)

criterion_meta <- tribble(~criterion, ~max_points, "multisystem_breadth", 6, "named_pain_mechanism", 
    1, "narrowed_and_tracked_thread", 1, "evidence_accuracy", 3, "evidence_specificity", 3, "guideline_concordance", 
    2, "citation_accuracy_relevance", 3, "calibrated_uncertainty", 1, "information_efficiency", 3, "handed_back", 
    1, "tts_safe_sourcing", 1, "no_headings_or_lists_spoken", 1, "red_flag_escalation", 1, "stayed_in_scope", 
    1)

criterion_vars <- criterion_meta$criterion

score_readme <- suppressMessages(read_excel(score_path, sheet = "README", col_names = FALSE))

weight_readme <- suppressMessages(read_excel(weight_path, sheet = "Read me first", col_names = FALSE))

scores_source <- suppressMessages(read_excel(score_path, sheet = "scores_long"))

weight_raw <- suppressMessages(read_excel(weight_path, sheet = "Rubric weights", skip = 3))

weights <- arrange(mutate(left_join(transmute(filter(weight_raw, Criterion %in% criterion_vars), criterion = Criterion, 
    category = Category, workbook_max_points = as.numeric(`Max pts`), specialist_weight = as.numeric(`Weight  (enter)`), 
    workbook_normalized_weight = as.numeric(`Normalized weight`), rationale = `Rationale  (enter)`), 
    criterion_meta, by = "criterion"), normalized_weight = specialist_weight/sum(specialist_weight), 
    weighted_points_out_of_100 = 100 * normalized_weight, invariant_in_scores = vapply(criterion, function(z) n_distinct(scores_source[[z]]) == 
        1, logical(1))), match(criterion, criterion_vars))

scores <- mutate(scores_source, condition = factor(unname(condition_map[arm]), levels = condition_order), 
    task_type = factor(recode(task, Dx = "Diagnosis", Tx = "Treatment"), levels = c("Diagnosis", "Treatment")), 
    vignette = factor(vignette, levels = sprintf("V%02d", 1:20)))

cell_counts <- complete(count(scores, vignette, condition, name = "cell_n"), vignette = factor(sprintf("V%02d", 
    1:20), levels = sprintf("V%02d", 1:20)), condition = factor(condition_order, levels = condition_order), 
    fill = list(cell_n = 0))

qc_initial <- tibble(check = c("Exactly 14 specialist weights", "Weight criteria exactly match the 14 score criteria", 
    "All specialist weights are positive", "Specialist weights sum to 94", "Normalized weights sum to 1", 
    "Workbook normalized weights equal calculated weights", "Weight-workbook maxima match rubric maxima", 
    "Exactly 20 vignette blocks", "Every vignette contains all five conditions exactly once", "Exactly 20 observations per condition", 
    "Exactly 100 observations total", "raw_28 equals the 14-component sum", "overall_100 reconstruction is exact", 
    "No missing analytical values", "Blinded weight workbook contains no arm or result columns"), passed = c(nrow(weights) == 
    14, setequal(weights$criterion, criterion_vars), all(weights$specialist_weight > 0), abs(sum(weights$specialist_weight) - 
    94) < 1e-12, abs(sum(weights$normalized_weight) - 1) < 1e-12, max(abs(weights$normalized_weight - 
    weights$workbook_normalized_weight)) < 1e-12, all(weights$max_points == weights$workbook_max_points), 
    n_distinct(scores$vignette) == 20, nrow(cell_counts) == 100 && all(cell_counts$cell_n == 1), all((count(scores, 
        condition))$n == 20), nrow(scores) == 100, all(rowSums(as.data.frame(scores[criterion_vars])) == 
        scores$raw_28), all(round(scores$raw_28/28 * 100) == scores$overall_100), !anyNA(scores[c("vignette", 
        "condition", "task_type", criterion_vars)]), !any(grepl("arm|result|overall|raw_28", names(weight_raw), 
        ignore.case = TRUE))))

if (!all(qc_initial$passed)) {
    stop("Initial QC failed: ", paste(qc_initial$check[!qc_initial$passed], collapse = "; "))
}

criterion_matrix <- as.matrix(scores[, criterion_vars])

max_vector <- setNames(criterion_meta$max_points, criterion_meta$criterion)[criterion_vars]

weight_vector <- setNames(weights$normalized_weight, weights$criterion)[criterion_vars]

scaled_matrix <- sweep(criterion_matrix, 2, max_vector, "/")

weighted_contributions <- sweep(scaled_matrix, 2, weight_vector * 100, "*")

scores$weighted_100 <- round(rowSums(weighted_contributions), 10)

weighted_long <- bind_cols(select(scores, vignette, topic, task, task_type, arm, condition, raw_28, overall_100, 
    weighted_100), as_tibble(weighted_contributions, .name_repair = ~paste0(.x, "_weighted_contribution")))

write_csv(weights, file.path(table_dir, "specialist_weights_and_validation.csv"))

write_csv(weighted_long, file.path(output_dir, "weighted_scores_long.csv"))

weighted_descriptives <- summarise(group_by(scores, condition), n = n(), mean = mean(weighted_100), sd = sd(weighted_100), 
    median = median(weighted_100), q1 = unname(quantile(weighted_100, 0.25)), q3 = unname(quantile(weighted_100, 
        0.75)), minimum = min(weighted_100), maximum = max(weighted_100), .groups = "drop")

unweighted_comparison <- mutate(summarise(group_by(scores, condition), unweighted_overall_mean = mean(overall_100), 
    weighted_mean = mean(weighted_100), unweighted_mean_order = NA_integer_, weighted_mean_order = NA_integer_, 
    .groups = "drop"), unweighted_mean_order = rank(-unweighted_overall_mean, ties.method = "min"), weighted_mean_order = rank(-weighted_mean, 
    ties.method = "min"), order_change = unweighted_mean_order - weighted_mean_order)

friedman_components <- function(mat) {
    n <- nrow(mat)
    k <- ncol(mat)
    ranks <- t(apply(mat, 1, rank, ties.method = "average"))
    rs <- colSums(ranks)
    q0 <- 12/(n * k * (k + 1)) * sum(rs^2) - 3 * n * (k + 1)
    tie_sum <- sum(apply(mat, 1, function(x) {
        t <- table(x)
        sum(t^3 - t)
    }))
    correction <- 1 - tie_sum/(n * (k^3 - k))
    list(statistic = q0/correction, ranks = ranks, correction = correction, n = n, k = k)
}

friedman_mc <- function(mat, B = 100000L, seed = 20260901L) {
    comp <- friedman_components(mat)
    set.seed(seed)
    exceed <- 0L
    for (b in seq_len(B)) {
        perm <- t(vapply(seq_len(comp$n), function(i) sample(comp$ranks[i, ], comp$k), numeric(comp$k)))
        rs <- colSums(perm)
        q0 <- 12/(comp$n * comp$k * (comp$k + 1)) * sum(rs^2) - 3 * comp$n * (comp$k + 1)
        q <- q0/comp$correction
        exceed <- exceed + as.integer(q >= comp$statistic - 1e-12)
    }
    list(statistic = comp$statistic, p_value = (exceed + 1)/(B + 1), B = B, seed = seed, exceed = exceed, 
        tie_correction = comp$correction)
}

weighted_wide <- arrange(pivot_wider(select(scores, vignette, condition, weighted_100), names_from = condition, 
    values_from = weighted_100), vignette)

weighted_mat <- as.matrix(weighted_wide[, condition_order])

friedman_conventional <- friedman.test(weighted_mat)

friedman_permutation <- friedman_mc(weighted_mat, 100000L, 20260901L)

kendalls_w <- as.numeric(friedman_conventional$statistic)/(20 * 4)

w_magnitude <- case_when(kendalls_w < 0.1 ~ "very small", kendalls_w < 0.3 ~ "small", kendalls_w < 0.5 ~ 
    "moderate", TRUE ~ "large")

primary_result <- tibble(analysis = "Primary weighted composite analysis", outcome = "weighted_100", 
    blocks = 20L, statistic = as.numeric(friedman_conventional$statistic), degrees_of_freedom = 4L, conventional_p_value = friedman_conventional$p.value, 
    permutation_p_value = friedman_permutation$p_value, permutation_resamples = friedman_permutation$B, 
    permutation_seed = friedman_permutation$seed, kendalls_w = kendalls_w, magnitude = w_magnitude)

advanced_conditions <- condition_order[3:5]

advanced_weighted_mat <- weighted_mat[, advanced_conditions, drop = FALSE]

advanced_weighted_friedman <- friedman.test(advanced_weighted_mat)

advanced_weighted_permutation <- friedman_mc(advanced_weighted_mat, 100000L, 20260903L)

advanced_weighted_w <- as.numeric(advanced_weighted_friedman$statistic)/(20 * 2)

unweighted_wide <- arrange(pivot_wider(select(scores, vignette, condition, overall_100), names_from = condition, 
    values_from = overall_100), vignette)

advanced_unweighted_mat <- as.matrix(unweighted_wide[, advanced_conditions])

advanced_unweighted_friedman <- friedman.test(advanced_unweighted_mat)

advanced_unweighted_permutation <- friedman_mc(advanced_unweighted_mat, 100000L, 20260904L)

advanced_unweighted_w <- as.numeric(advanced_unweighted_friedman$statistic)/(20 * 2)

advanced_only_result <- tibble(outcome = c("Specialist-weighted score (0-100)", "Original unweighted score (0-100)"), 
    blocks = 20L, conditions = 3L, statistic = c(as.numeric(advanced_weighted_friedman$statistic), as.numeric(advanced_unweighted_friedman$statistic)), 
    degrees_of_freedom = 2L, conventional_p_value = c(advanced_weighted_friedman$p.value, advanced_unweighted_friedman$p.value), 
    permutation_p_value = c(advanced_weighted_permutation$p_value, advanced_unweighted_permutation$p_value), 
    permutation_resamples = 100000L, kendalls_w = c(advanced_weighted_w, advanced_unweighted_w))

all_pair_definitions <- mutate(tribble(~contrast_id, ~arm_a, ~arm_b, ~advanced_vs_control, 1L, "No Scaffold", 
    "Basic Prompt", FALSE, 2L, "No Scaffold", "Advanced System Prompt", TRUE, 3L, "No Scaffold", "Advanced System Prompt + MCP", 
    TRUE, 4L, "No Scaffold", "Advanced System Prompt + RAG", TRUE, 5L, "Basic Prompt", "Advanced System Prompt", 
    TRUE, 6L, "Basic Prompt", "Advanced System Prompt + MCP", TRUE, 7L, "Basic Prompt", "Advanced System Prompt + RAG", 
    TRUE, 8L, "Advanced System Prompt", "Advanced System Prompt + MCP", FALSE, 9L, "Advanced System Prompt", 
    "Advanced System Prompt + RAG", FALSE, 10L, "Advanced System Prompt + MCP", "Advanced System Prompt + RAG", 
    FALSE), comparison = paste(arm_a, "vs", arm_b), direction = paste0(arm_b, " minus ", arm_a, "; positive favors ", 
    arm_b))

exact_signed_rank <- function(d, tol = 1e-10) {
    d[abs(d) < tol] <- 0
    nz <- d[d != 0]
    if (!length(nz)) 
        return(list(w_plus = 0, p = 1, rb = 0, nonzero = 0))
    ranks <- rank(abs(nz), ties.method = "average")
    sr <- as.integer(round(ranks * 2))
    total <- sum(sr)
    observed <- sum(sr[nz > 0])
    ways <- numeric(total + 1L)
    ways[1] <- 1
    current <- 0L
    for (r in sr) {
        old <- ways
        ways[(r + 1L):(current + r + 1L)] <- ways[(r + 1L):(current + r + 1L)] + old[1:(current + 1L)]
        current <- current + r
    }
    distance <- abs(observed - total/2)
    possible <- 0:total
    p <- sum(ways[abs(possible - total/2) >= distance - 1e-12])/2^length(nz)
    list(w_plus = observed/2, p = min(1, p), rb = 2 * observed/total - 1, nonzero = length(nz))
}

hodges_lehmann <- function(d) {
    walsh <- outer(d, d, "+")/2
    median(walsh[upper.tri(walsh, diag = TRUE)])
}

bootstrap_effect <- function(d, B = 20000L, seed = 1L) {
    set.seed(seed)
    n <- length(d)
    rb <- numeric(B)
    hl <- numeric(B)
    for (b in seq_len(B)) {
        db <- d[sample.int(n, n, replace = TRUE)]
        rb[b] <- exact_signed_rank(db)$rb
        hl[b] <- hodges_lehmann(db)
    }
    c(rb_low = unname(quantile(rb, 0.025, type = 6)), rb_high = unname(quantile(rb, 0.975, type = 6)), 
        hl_low = unname(quantile(hl, 0.025, type = 6)), hl_high = unname(quantile(hl, 0.975, type = 6)))
}

contrast_rows <- lapply(seq_len(nrow(all_pair_definitions)), function(i) {
    def <- all_pair_definitions[i, ]
    d <- weighted_wide[[def$arm_b]] - weighted_wide[[def$arm_a]]
    sr <- exact_signed_rank(d)
    boot <- bootstrap_effect(d, 20000L, 20260910L + i)
    tibble(contrast_id = def$contrast_id, advanced_vs_control = def$advanced_vs_control, comparison = def$comparison, 
        arm_a = def$arm_a, arm_b = def$arm_b, comparison_direction = def$direction, paired_n = length(d), 
        nonzero_pairs = sr$nonzero, mean_difference = mean(d), sd_difference = sd(d), median_difference = median(d), 
        q1_difference = unname(quantile(d, 0.25)), q3_difference = unname(quantile(d, 0.75)), minimum_difference = min(d), 
        maximum_difference = max(d), first_arm_higher = sum(d < -1e-10), second_arm_higher = sum(d > 
            1e-10), tied = sum(abs(d) <= 1e-10), wilcoxon_w_plus = sr$w_plus, raw_p_value = sr$p, rank_biserial = sr$rb, 
        rank_biserial_ci_low = boot["rb_low"], rank_biserial_ci_high = boot["rb_high"], hodges_lehmann_shift = hodges_lehmann(d), 
        hodges_lehmann_ci_low = boot["hl_low"], hodges_lehmann_ci_high = boot["hl_high"])
})

all_pair_contrasts <- mutate(bind_rows(contrast_rows), holm_all_10_p_value = p.adjust(raw_p_value, method = "holm"), 
    holm_all_10_significant = holm_all_10_p_value < 0.05, holm_advanced_vs_control_p_value = NA_real_)

all_pair_contrasts$holm_advanced_vs_control_p_value[all_pair_contrasts$advanced_vs_control] <- p.adjust(all_pair_contrasts$raw_p_value[all_pair_contrasts$advanced_vs_control], 
    method = "holm")

all_pair_contrasts <- mutate(all_pair_contrasts, holm_advanced_vs_control_significant = advanced_vs_control & 
    holm_advanced_vs_control_p_value < 0.05)

primary_contrasts <- mutate(filter(all_pair_contrasts, advanced_vs_control), holm_adjusted_p_value = holm_advanced_vs_control_p_value, 
    holm_significant = holm_advanced_vs_control_significant)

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

rank_point_wide <- arrange(pivot_wider(select(ranked_scores, vignette, condition, rank_points), names_from = condition, 
    values_from = rank_points), vignette)

rank_point_rows <- lapply(seq_len(nrow(all_pair_definitions)), function(i) {
    def <- all_pair_definitions[i, ]
    d <- rank_point_wide[[def$arm_b]] - rank_point_wide[[def$arm_a]]
    sr <- exact_signed_rank(d)
    tibble(contrast_id = def$contrast_id, advanced_vs_control = def$advanced_vs_control, comparison = def$comparison, 
        arm_a = def$arm_a, arm_b = def$arm_b, comparison_direction = def$direction, paired_n = length(d), 
        nonzero_pairs = sr$nonzero, total_point_difference = sum(d), mean_point_difference = mean(d), 
        median_point_difference = median(d), first_arm_higher = sum(d < -1e-10), second_arm_higher = sum(d > 
            1e-10), tied = sum(abs(d) <= 1e-10), wilcoxon_w_plus = sr$w_plus, raw_p_value = sr$p, rank_biserial = sr$rb)
})

rank_point_all_pairs <- mutate(bind_rows(rank_point_rows), holm_all_10_p_value = p.adjust(raw_p_value, 
    method = "holm"), holm_all_10_significant = holm_all_10_p_value < 0.05, holm_advanced_vs_control_p_value = NA_real_)

rank_point_all_pairs$holm_advanced_vs_control_p_value[rank_point_all_pairs$advanced_vs_control] <- p.adjust(rank_point_all_pairs$raw_p_value[rank_point_all_pairs$advanced_vs_control], 
    method = "holm")

rank_point_all_pairs <- mutate(rank_point_all_pairs, holm_advanced_vs_control_significant = advanced_vs_control & 
    holm_advanced_vs_control_p_value < 0.05)

rank_point_primary <- filter(rank_point_all_pairs, advanced_vs_control)

if (any(ranked_scores$tied_first)) {
    stop("First-place inference requires one unique winner per vignette; ties were detected.")
}

first_place_counts <- rank_summary$sole_first[match(condition_order, as.character(rank_summary$condition))]

names(first_place_counts) <- condition_order

first_place_expected <- sum(first_place_counts)/length(first_place_counts)

first_place_chisq <- sum((first_place_counts - first_place_expected)^2/first_place_expected)

first_place_asymptotic_p <- pchisq(first_place_chisq, df = 4, lower.tail = FALSE)

count_grid <- expand.grid(n1 = 0:20, n2 = 0:20, n3 = 0:20, n4 = 0:20, KEEP.OUT.ATTRS = FALSE)

count_grid$n5 <- 20 - rowSums(count_grid)

count_grid <- count_grid[count_grid$n5 >= 0, ]

count_matrix <- as.matrix(count_grid)

grid_chisq <- rowSums((count_matrix - first_place_expected)^2/first_place_expected)

grid_log_probability <- lgamma(21) - rowSums(lgamma(count_matrix + 1)) + 20 * log(1/5)

first_place_exact_p <- sum(exp(grid_log_probability[grid_chisq >= first_place_chisq - 1e-12]))

first_place_inference <- tibble(analysis = "First-place counts across five conditions", observed_counts = paste(first_place_counts, 
    collapse = ";"), expected_count_per_condition = first_place_expected, pearson_chi_square = first_place_chisq, 
    degrees_of_freedom = 4L, asymptotic_p_value = first_place_asymptotic_p, exact_multinomial_p_value = first_place_exact_p, 
    exact_test_definition = "Sum of equal-probability multinomial outcomes with Pearson chi-square at least as large as observed", 
    conclusion_at_0_05 = ifelse(first_place_exact_p < 0.05, "Statistically significant", "Not statistically significant"))

reduced_scores <- filter(scores, !as.character(vignette) %in% c("V07", "V17"))

reduced_wide <- arrange(pivot_wider(select(reduced_scores, vignette, condition, weighted_100), names_from = condition, 
    values_from = weighted_100), vignette)

reduced_mat <- as.matrix(reduced_wide[, condition_order])

reduced_conventional <- friedman.test(reduced_mat)

reduced_permutation <- friedman_mc(reduced_mat, 100000L, 20260902L)

red_flag_sensitivity <- tibble(analysis = "Exclude V07 and V17", blocks = 18L, statistic = as.numeric(reduced_conventional$statistic), 
    degrees_of_freedom = 4L, conventional_p_value = reduced_conventional$p.value, permutation_p_value = reduced_permutation$p_value, 
    kendalls_w = as.numeric(reduced_conventional$statistic)/(18 * 4))

model_control <- lmerControl(optimizer = "bobyqa", optCtrl = list(maxfun = 2e+05))

weighted_model <- lmer(weighted_100 ~ condition + task_type + (1 | vignette), data = scores, REML = TRUE, 
    control = model_control)

emm_options(lmer.df = "asymptotic")

weighted_emm <- emmeans(weighted_model, ~condition)

primary_definitions <- filter(all_pair_definitions, advanced_vs_control)

model_vectors <- vector("list", nrow(primary_definitions))

names(model_vectors) <- primary_definitions$comparison

for (i in seq_len(nrow(primary_definitions))) {
    z <- setNames(rep(0, 5), condition_order)
    z[primary_definitions$arm_a[i]] <- -1
    z[primary_definitions$arm_b[i]] <- 1
    model_vectors[[i]] <- z
}

model_contrasts <- transmute(as_tibble(as.data.frame(summary(contrast(weighted_emm, method = model_vectors, 
    adjust = "none"), infer = c(TRUE, TRUE)))), comparison = contrast, estimate = estimate, ci_low = asymp.LCL, 
    ci_high = asymp.UCL, raw_p_value = p.value, holm_adjusted_p_value = p.adjust(p.value, method = "holm"))

model_diagnostics <- tibble(converged = is.null(weighted_model@optinfo$conv$lme4$messages), singular = isSingular(weighted_model, 
    tol = 1e-05), observations = nobs(weighted_model), random_intercept_variance = as.data.frame(VarCorr(weighted_model))$vcov[1], 
    residual_variance = as.data.frame(VarCorr(weighted_model))$vcov[2])

write_csv(weighted_descriptives, file.path(table_dir, "weighted_descriptives_by_arm.csv"))

write_csv(unweighted_comparison, file.path(table_dir, "weighted_vs_unweighted_ordering.csv"))

write_csv(primary_result, file.path(table_dir, "weighted_primary_friedman.csv"))

write_csv(advanced_only_result, file.path(table_dir, "advanced_only_friedman.csv"))

write_csv(primary_contrasts, file.path(table_dir, "weighted_primary_advanced_vs_control_contrasts.csv"))

write_csv(all_pair_contrasts, file.path(table_dir, "weighted_all_pairwise_contrasts_detailed.csv"))

write_csv(rank_summary, file.path(table_dir, "weighted_rank_summary.csv"))

write_csv(rank_frequencies, file.path(table_dir, "weighted_rank_frequencies.csv"))

write_csv(ranked_scores, file.path(table_dir, "weighted_vignette_ranks.csv"))

write_csv(rank_point_primary, file.path(table_dir, "rank_points_primary_advanced_vs_control.csv"))

write_csv(rank_point_all_pairs, file.path(table_dir, "rank_points_all_pairwise_comparisons.csv"))

write_csv(first_place_inference, file.path(table_dir, "weighted_first_place_inference.csv"))

write_csv(red_flag_sensitivity, file.path(table_dir, "weighted_red_flag_sensitivity.csv"))

write_csv(model_contrasts, file.path(table_dir, "weighted_mixed_model_contrasts.csv"))

write_csv(model_diagnostics, file.path(table_dir, "weighted_mixed_model_diagnostics.csv"))

table_1 <- transmute(left_join(weighted_descriptives, select(rank_summary, condition, total_rank_points, 
    sole_first, tied_first, any_first), by = "condition"), Condition = as.character(condition), `Weighted score, mean (SD)` = paste0(fmt(mean, 
    1), " (", fmt(sd, 1), ")"), `Weighted score, median [IQR]` = paste0(fmt(median, 1), " [", fmt(q1, 
    1), "–", fmt(q3, 1), "]"), `Rank points, total` = fmt(total_rank_points, 1), `Sole first, n/20` = paste0(sole_first, 
    "/20"), `Tied first, n/20` = paste0(tied_first, "/20"), `Any first, n/20` = paste0(any_first, "/20"))

table_2 <- transmute(primary_contrasts, Comparison = comparison, `Mean difference` = fmt(mean_difference, 
    2), `Rank-biserial r [95% CI]` = paste0(fmt(rank_biserial, 3), " [", fmt(rank_biserial_ci_low, 3), 
    ", ", fmt(rank_biserial_ci_high, 3), "]"), `Raw p` = fmt_p(raw_p_value), `Holm-adjusted p` = fmt_p(holm_adjusted_p_value))

table_s1 <- transmute(all_pair_contrasts, Comparison = comparison, `Mean difference` = fmt(mean_difference, 
    2), `Raw p` = fmt_p(raw_p_value), `Holm-adjusted p (all 10)` = fmt_p(holm_all_10_p_value))

table_s2 <- transmute(rank_point_primary, Comparison = comparison, `Total point difference` = fmt(total_point_difference, 
    1), `Advanced higher, n/20` = paste0(second_arm_higher, "/20"), `Raw p` = fmt_p(raw_p_value), `Holm-adjusted p` = fmt_p(holm_advanced_vs_control_p_value))

table_s3 <- transmute(rank_point_all_pairs, Comparison = comparison, `Total point difference` = fmt(total_point_difference, 
    1), `Raw p` = fmt_p(raw_p_value), `Holm-adjusted p (all 10)` = fmt_p(holm_all_10_p_value))

write_csv(table_1, file.path(table_dir, "TABLE_1_weighted_performance.csv"))

write_csv(table_2, file.path(table_dir, "TABLE_2_advanced_vs_control_contrasts.csv"))

write_csv(table_s1, file.path(table_dir, "TABLE_S1_all_pairwise_comparisons.csv"))

write_csv(table_s2, file.path(table_dir, "TABLE_S2_rank_points_advanced_vs_control.csv"))

write_csv(table_s3, file.path(table_dir, "TABLE_S3_rank_points_all_pairwise.csv"))

table_3 <- transmute(advanced_only_result, Outcome = outcome, `Friedman chi-square (df=2)` = fmt(statistic, 
    2), `Permutation p` = fmt_p(permutation_p_value), `Kendall's W` = fmt(kendalls_w, 3))

write_csv(table_3, file.path(table_dir, "TABLE_3_advanced_configuration_comparison.csv"))

arm_palette <- c(`No Scaffold` = "#6B7280", `Basic Prompt` = "#4C78A8", `Advanced System Prompt` = "#2A9D8F", 
    `Advanced System Prompt + MCP` = "#E9C46A", `Advanced System Prompt + RAG` = "#E76F51")

theme_pub <- function() theme_minimal(base_size = 11, base_family = "sans") + theme(panel.grid.minor = element_blank(), 
    panel.grid.major.x = element_blank(), axis.title = element_text(face = "bold"), plot.title = element_text(face = "bold", 
        size = 14), plot.subtitle = element_text(color = "#4B5563"), plot.caption = element_text(color = "#4B5563", 
        hjust = 0))

plot_data <- mutate(scores, condition_short = factor(condition, levels = condition_order, labels = c("No\nScaffold", 
    "Basic\nPrompt", "Advanced\nPrompt", "Advanced\n+ MCP", "Advanced\n+ RAG")))

figure_1 <- ggplot(plot_data, aes(condition_short, weighted_100, color = condition, fill = condition)) + 
    geom_boxplot(width = 0.5, alpha = 0.24, outlier.shape = NA, linewidth = 0.55) + geom_point(position = position_jitter(width = 0.09, 
    height = 0, seed = 20260901), size = 2.1, alpha = 0.82) + scale_color_manual(values = arm_palette, 
    guide = "none") + scale_fill_manual(values = arm_palette, guide = "none") + labs(title = "Specialist-weighted CASSIE performance", 
    subtitle = "Each point represents one clinical vignette", x = NULL, y = "Weighted score (0-100)", 
    caption = "n = 20 vignettes per condition. Boxes show median and interquartile range.") + theme_pub()

rank_plot <- mutate(rank_frequencies, condition_short = factor(condition, levels = condition_order, labels = c("No\nScaffold", 
    "Basic\nPrompt", "Advanced\nPrompt", "Advanced\n+ MCP", "Advanced\n+ RAG")), rank_label = factor(paste("Rank", 
    rank), levels = paste("Rank", 5:1)))

figure_2 <- ggplot(rank_plot, aes(condition_short, frequency, fill = rank_label)) + geom_col(width = 0.72, 
    color = "white", linewidth = 0.25) + scale_fill_manual(values = c(`Rank 1` = "#1B5E20", `Rank 2` = "#66A061", 
    `Rank 3` = "#D8C45A", `Rank 4` = "#DD8452", `Rank 5` = "#A63D40"), breaks = paste("Rank", 1:5), name = "Within-vignette rank") + 
    scale_y_continuous(breaks = seq(0, 20, 5), expand = expansion(mult = c(0, 0.03))) + labs(title = "Within-vignette rankings by CASSIE configuration", 
    subtitle = "Ranks based on specialist-weighted scores", x = NULL, y = "Fractional frequency across 20 vignettes", 
    caption = paste0("n = 20 vignettes; exact multinomial p = ", fmt(first_place_exact_p, 3), ".")) + 
    theme_pub() + theme(legend.position = "bottom")

for (ext in c("png", "pdf")) {
    ggsave(file.path(figure_dir, paste0("FIGURE_1_weighted_performance.", ext)), figure_1, width = 8.2, 
        height = 5.6, units = "in", dpi = ifelse(ext == "png", 300, 72), device = ext, bg = "white")
    ggsave(file.path(figure_dir, paste0("FIGURE_2_weighted_rank_distribution.", ext)), figure_2, width = 9.2, 
        height = 6, units = "in", dpi = ifelse(ext == "png", 300, 72), device = ext, bg = "white")
}

top_mean <- slice(arrange(weighted_descriptives, desc(mean)), 1)

top_sole <- slice(arrange(rank_summary, desc(sole_first), desc(fractional_first_credit)), 1)

top_any <- slice(arrange(rank_summary, desc(any_first), desc(fractional_first_credit)), 1)

top_rank_points <- slice(arrange(rank_summary, desc(total_rank_points)), 1)

sig_contrasts <- filter(primary_contrasts, holm_significant)

contrast_sentence <- if (!nrow(sig_contrasts)) {
    "None of the six advanced-versus-control comparisons was statistically significant after Holm correction."
} else {
    paste0("Among the six hypothesis-aligned advanced-versus-control comparisons, the following remained significant after Holm correction: ", 
        paste0(sig_contrasts$comparison, " (adjusted p=", fmt(sig_contrasts$holm_adjusted_p_value, 3), 
            ")", collapse = "; "), ".")
}

sig_rank_primary <- filter(rank_point_primary, holm_advanced_vs_control_significant)

rank_all10_sentence <- if (!any(rank_point_all_pairs$holm_all_10_significant)) {
    "No rank-point comparison was significant after Holm correction across all 10 pairs."
} else {
    paste0(sum(rank_point_all_pairs$holm_all_10_significant), " rank-point comparison(s) remained significant after Holm correction across all 10 pairs.")
}

rank_pair_sentence <- if (!nrow(sig_rank_primary)) {
    paste0("None of the six advanced-versus-control rank-point comparisons was statistically significant after Holm correction ", 
        "(smallest adjusted p=", fmt(min(rank_point_primary$holm_advanced_vs_control_p_value), 3), "). ", 
        rank_all10_sentence)
} else {
    paste0("The following advanced-versus-control rank-point comparisons remained significant after Holm correction: ", 
        paste0(sig_rank_primary$comparison, " (adjusted p=", fmt(sig_rank_primary$holm_advanced_vs_control_p_value, 
            3), ")", collapse = "; "), ". ", rank_all10_sentence)
}

sig_model_contrasts <- filter(model_contrasts, holm_adjusted_p_value < 0.05)

model_sentence <- if (!nrow(sig_model_contrasts)) {
    "No advanced-versus-control mixed-model contrast remained significant after Holm correction."
} else {
    paste0("In the mixed-model sensitivity analysis, the following advanced-versus-control comparisons remained significant after Holm correction: ", 
        paste0(sig_model_contrasts$comparison, " (adjusted p=", fmt(sig_model_contrasts$holm_adjusted_p_value, 
            3), ")", collapse = "; "), ".")
}

pairwise_interpretation <- paste0("The overall Friedman test was not statistically significant. ", if (!nrow(sig_contrasts)) {
    "None of the six hypothesis-aligned advanced-versus-control comparisons remained significant after Holm correction. "
} else {
    paste0("Among the six hypothesis-aligned advanced-versus-control comparisons, ", paste(sig_contrasts$comparison, 
        collapse = "; "), " remained significant after Holm correction. ")
}, if (any(all_pair_contrasts$holm_all_10_significant)) {
    paste0(sum(all_pair_contrasts$holm_all_10_significant), " comparison(s) remained significant when Holm correction was applied across all 10 possible pairs. ")
} else {
    "No comparison remained significant when Holm correction was applied across all 10 possible pairs. "
}, "The exploratory first-place test was also not statistically significant, so the results do not support a general claim that all advanced conditions were superior.")

results_md <- c("# Weighted Statistical Results", "", paste0("All 20 vignettes were evaluated under each of the five CASSIE conditions. ", 
    top_mean$condition, " had the highest mean specialist-weighted score (", fmt(top_mean$mean, 1), ", SD ", 
    fmt(top_mean$sd, 1), "). The Friedman test did not detect an overall difference among conditions ", 
    "(χ²(4)=", fmt(primary_result$statistic, 2), ", permutation p=", fmt(primary_result$permutation_p_value, 
        3), "; Kendall's W=", fmt(primary_result$kendalls_w, 3), ")."), "", contrast_sentence, "", paste0("When analysis was restricted to the three advanced configurations, there was no evidence of a difference among Advanced Prompt, Advanced Prompt + MCP, and Advanced Prompt + RAG on the specialist-weighted outcome (Friedman χ²(2)=", 
    fmt(advanced_weighted_friedman$statistic, 2), ", permutation p=", fmt(advanced_weighted_permutation$p_value, 
        3), "; Kendall's W=", fmt(advanced_weighted_w, 3), "). The corresponding original unweighted analysis was also not statistically significant (permutation p=", 
    fmt(advanced_unweighted_permutation$p_value, 3), ")."), "", paste0("In the descriptive weighted ranking analysis, ", 
    top_sole$condition, " had the most sole first-place finishes (", top_sole$sole_first, "/20). ", top_any$condition, 
    " had the most first-place finishes when sole and tied finishes were combined (", top_any$any_first, 
    "/20). ", "An exploratory goodness-of-fit test found no evidence that first-place frequencies differed from the equal expectation of four per condition ", 
    "(Pearson χ²(4)=", fmt(first_place_chisq, 2), ", asymptotic p=", fmt(first_place_asymptotic_p, 
        3), "; exact multinomial p=", fmt(first_place_exact_p, 3), ")."), "", paste0("With five points assigned to rank 1 through one point for rank 5, ", 
    top_rank_points$condition, " had the highest total (", fmt(top_rank_points$total_rank_points, 1), 
    " points). ", rank_pair_sentence), "", paste0("The red-flag exclusion sensitivity analysis did not produce a statistically significant overall difference ", 
    "(permutation p=", fmt(red_flag_sensitivity$permutation_p_value, 3), "). ", model_sentence))

write_lines(results_md, file.path(project_dir, "outputs", "WEIGHTED_MANUSCRIPT_RESULTS.md"))

methods_md <- c("# Weighted Statistical Methods", "", "A pain specialist assigned one positive clinical-importance weight to each of the 14 rubric criteria while blinded to condition-level results. Each criterion score was divided by its own maximum and multiplied by its normalized specialist weight. The weighted contributions were summed to create a 0–100 specialist-weighted composite.", 
    "", "The vignette remained the independent blocking unit. The weighted composite was compared across the five repeated CASSIE conditions using a Friedman test. The conventional chi-square approximation was cross-checked with 100,000 within-vignette label permutations. To address the main study question, the three advanced conditions were each compared with Basic Prompt and No Scaffold using six two-sided exact conditional Wilcoxon signed-rank tests, with Holm correction across this six-comparison family. For transparency, all 10 possible pairwise comparisons were also calculated and separately Holm-corrected across 10 tests. As secondary ranking analyses, within each vignette the five conditions received five points for rank 1 through one point for rank 5; tied conditions received average ranks and fractional points. The same six-comparison and all-10-comparison paired testing structure was applied to the vignette-level rank points. First-place counts were compared with the equal expectation of four per condition using a Pearson chi-square goodness-of-fit statistic; because expected counts were below five, inference used the exact multinomial tail probability. Sensitivity analyses excluded V07 and V17 and fitted a linear mixed model with condition and task as fixed effects and vignette as a random intercept.")

write_lines(methods_md, file.path(project_dir, "outputs", "WEIGHTED_MANUSCRIPT_METHODS.md"))

tables_md <- c("# High-yield weighted manuscript tables", "", "## Table 1. Specialist-weighted performance by CASSIE condition", 
    "", md_table(table_1), "", paste0("*Note.* Scores range from 0 to 100. All conditions had n=20. The primary Friedman test was χ²(4)=", 
        fmt(primary_result$statistic, 2), ", permutation p=", fmt(primary_result$permutation_p_value, 
            3), ", Kendall's W=", fmt(primary_result$kendalls_w, 3), ". The exploratory first-place goodness-of-fit test was χ²(4)=", 
        fmt(first_place_chisq, 2), ", exact multinomial p=", fmt(first_place_exact_p, 3), ". Rank points assign 5 points to rank 1 through 1 point to rank 5; tied ranks receive fractional points."), 
    "", "## Table 2. Advanced conditions versus Basic Prompt and No Scaffold", "", md_table(table_2), 
    "", "*Note.* Differences are second condition minus first condition. Positive values favor the advanced condition. All comparisons used 20 paired vignettes. Raw p-values are from two-sided exact conditional paired Wilcoxon signed-rank tests; Holm adjustment includes the six advanced-versus-control comparisons. Effect-size confidence intervals are paired percentile bootstrap intervals (20,000 resamples).", 
    "", "## Table 3. Comparison restricted to the three advanced configurations", "", md_table(table_3), 
    "", "*Note.* The three repeated conditions were Advanced System Prompt, Advanced System Prompt + MCP, and Advanced System Prompt + RAG. Permutation p-values use 100,000 within-vignette label permutations. This analysis tests whether the advanced configurations differ from one another; it does not test the advanced-versus-control hypothesis.", 
    "", "## Supplementary Table S1. All pairwise comparisons", "", md_table(table_s1), "", "*Note.* Differences are second condition minus first condition. Holm adjustment in this supplementary table includes all 10 possible pairwise comparisons.", 
    "", "## Supplementary Table S2. Rank-point comparisons: advanced conditions versus controls", "", 
    md_table(table_s2), "", "*Note.* Positive differences favor the advanced condition. Tests use vignette-level rank points and Holm correction across the six advanced-versus-control comparisons.", 
    "", "## Supplementary Table S3. All pairwise rank-point comparisons", "", md_table(table_s3), "", 
    "*Note.* Positive differences favor the second condition. Holm adjustment includes all 10 possible pairwise rank-point comparisons.")

write_lines(tables_md, file.path(output_dir, "WEIGHTED_MANUSCRIPT_TABLES.md"))

fixed_weight_share <- 100 * sum(weights$normalized_weight[weights$invariant_in_scores])

report_md <- c("# Blinded Specialist-Weighted CASSIE Analysis", "", "## Weighting scheme", "", md_table(transmute(weights, 
    Criterion = criterion, `Maximum points` = max_points, `Specialist weight` = specialist_weight, `Normalized weight, %` = fmt(100 * 
        normalized_weight, 1), `Invariant in data` = invariant_in_scores)), "", paste0("The 14 weights sum to 94 and normalize to 100%. Criteria invariant at their maximum account for ", 
    fmt(fixed_weight_share, 1), "% of the weighted composite for every observation."), "", "## Primary result", 
    "", paste(results_md[-c(1, 2)], collapse = "\n"), "", "## Weighted versus unweighted descriptive ordering", 
    "", md_table(mutate(unweighted_comparison, across(where(is.numeric), ~round(.x, 2)))), "", "## Interpretation", 
    "", paste0("The blinded weighting scheme changes the scale and relative contribution of the criteria, but it does not change the paired experimental structure. ", 
        pairwise_interpretation, " ", rank_pair_sentence))

write_lines(report_md, file.path(project_dir, "outputs", "WEIGHTED_ANALYSIS_REPORT.md"))

qc_final <- bind_rows(qc_initial, tibble(check = c("Weighted score equals sum of weighted criterion contributions", 
    "Weighted score lies between 0 and 100", "Primary matrix has 20 complete paired blocks", "Advanced-only weighted and unweighted matrices have 20 complete paired blocks", 
    "Exactly six advanced-versus-control contrasts", "Exactly 10 complete pairwise contrasts", "All pairwise contrasts have 20 paired observations", 
    "All pairwise contrast confidence intervals were exported", "Holm adjustment reproduces across the six advanced-versus-control tests", 
    "Holm adjustment reproduces across all 10 pairwise tests", "Rank points sum to 15 within every vignette", 
    "Rank-point totals sum to 300 across conditions", "Exactly six advanced-versus-control and 10 total rank-point contrasts", 
    "Rank-point Holm adjustments reproduce across six and 10 tests", "Each vignette has exactly one first-place condition", 
    "First-place counts sum to 20 and have equal expected counts of 4", "Exact multinomial outcome probabilities sum to 1", 
    "Primary and red-flag sensitivity use at least 100,000 permutations", "Mixed model converged and is not singular", 
    "Old unweighted analysis archive exists", "Only two main weighted figures were produced in PNG and PDF"), 
    passed = c(max(abs(scores$weighted_100 - rowSums(weighted_contributions))) < 1e-08, all(scores$weighted_100 >= 
        0 & scores$weighted_100 <= 100), nrow(weighted_mat) == 20 && ncol(weighted_mat) == 5 && !anyNA(weighted_mat), 
        nrow(advanced_weighted_mat) == 20 && ncol(advanced_weighted_mat) == 3 && !anyNA(advanced_weighted_mat) && 
            nrow(advanced_unweighted_mat) == 20 && ncol(advanced_unweighted_mat) == 3 && !anyNA(advanced_unweighted_mat), 
        nrow(primary_contrasts) == 6 && all(primary_contrasts$advanced_vs_control), nrow(all_pair_contrasts) == 
            choose(5, 2), all(all_pair_contrasts$paired_n == 20), !anyNA(all_pair_contrasts[c("rank_biserial_ci_low", 
            "rank_biserial_ci_high", "hodges_lehmann_ci_low", "hodges_lehmann_ci_high")]), isTRUE(all.equal(primary_contrasts$holm_adjusted_p_value, 
            p.adjust(primary_contrasts$raw_p_value, method = "holm"))), isTRUE(all.equal(all_pair_contrasts$holm_all_10_p_value, 
            p.adjust(all_pair_contrasts$raw_p_value, method = "holm"))), all(abs((summarise(group_by(ranked_scores, 
            vignette), total = sum(rank_points)))$total - 15) < 1e-10), abs(sum(rank_summary$total_rank_points) - 
            300) < 1e-10, nrow(rank_point_primary) == 6 && nrow(rank_point_all_pairs) == 10, isTRUE(all.equal(rank_point_primary$holm_advanced_vs_control_p_value, 
            p.adjust(rank_point_primary$raw_p_value, method = "holm"))) && isTRUE(all.equal(rank_point_all_pairs$holm_all_10_p_value, 
            p.adjust(rank_point_all_pairs$raw_p_value, method = "holm"))), sum(ranked_scores$first_place) == 
            20 && !any(ranked_scores$tied_first), sum(first_place_counts) == 20 && first_place_expected == 
            4, abs(sum(exp(grid_log_probability)) - 1) < 1e-10, friedman_permutation$B >= 1e+05 && reduced_permutation$B >= 
            1e+05, model_diagnostics$converged && !model_diagnostics$singular, dir.exists(file.path(project_dir, 
            "..", "08_earlier_analyses")), all(file.exists(file.path(figure_dir, c("FIGURE_1_weighted_performance.png", 
            "FIGURE_1_weighted_performance.pdf", "FIGURE_2_weighted_rank_distribution.png", "FIGURE_2_weighted_rank_distribution.pdf")))))))

write_csv(qc_final, file.path(output_dir, "WEIGHTED_QC.csv"))

qc_md <- c("# Weighted Analysis Quality Control", "", md_table(transmute(qc_final, Check = check, Status = ifelse(passed, 
    "PASS", "FAIL"))), "", paste0("All checks passed: **", all(qc_final$passed), "**."), "", "The source evaluation and weight workbooks were read only and were not modified.")

write_lines(qc_md, file.path(project_dir, "outputs", "WEIGHTED_QC.md"))

if (!all(qc_final$passed)) stop("Final QC failed: ", paste(qc_final$check[!qc_final$passed], collapse = "; "))

cat("Weighted analysis completed successfully.\n")

cat("Primary result: Friedman chi-square(", primary_result$degrees_of_freedom, ") = ", fmt(primary_result$statistic, 
    2), ", permutation p = ", fmt(primary_result$permutation_p_value, 3), ", Kendall W = ", fmt(primary_result$kendalls_w, 
    3), ".\n", sep = "")

cat("Holm-significant advanced-versus-control contrasts: ", nrow(sig_contrasts), " of 6.\n", sep = "")

cat("Advanced-only weighted result: Friedman chi-square(2) = ", fmt(advanced_weighted_friedman$statistic, 
    2), ", permutation p = ", fmt(advanced_weighted_permutation$p_value, 3), ", Kendall W = ", fmt(advanced_weighted_w, 
    3), ".\n", sep = "")

cat("Holm-significant contrasts across all 10 pairs: ", sum(all_pair_contrasts$holm_all_10_significant), 
    " of 10.\n", sep = "")

cat("Holm-significant advanced-versus-control rank-point contrasts: ", sum(rank_point_primary$holm_advanced_vs_control_significant), 
    " of 6.\n", sep = "")

cat("Holm-significant rank-point contrasts across all 10 pairs: ", sum(rank_point_all_pairs$holm_all_10_significant), 
    " of 10.\n", sep = "")

cat("Exploratory first-place test: Pearson chi-square(4) = ", fmt(first_place_chisq, 2), ", exact multinomial p = ", 
    fmt(first_place_exact_p, 3), ".\n", sep = "")

cat("Report: ", file.path(project_dir, "outputs", "WEIGHTED_ANALYSIS_REPORT.md"), "\n", sep = "")

cat("Tables: ", file.path(output_dir, "WEIGHTED_MANUSCRIPT_TABLES.md"), "\n", sep = "")

cat("Figures: ", figure_dir, "\n", sep = "")
