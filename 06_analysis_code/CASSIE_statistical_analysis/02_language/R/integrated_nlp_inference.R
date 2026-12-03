# CASSIE Integrated language metric inference and exploratory correlations.
# Status: Six outcome analysis with terminology exploratory.

suppressPackageStartupMessages({
    library(dplyr)
    library(tidyr)
    library(readr)
    library(ggplot2)
    library(rstatix)
    library(patchwork)
    library(stringr)
})

input_file <- "data/cassie_integrated_nlp_metrics.csv"

output_dir <- "results/integrated"

table_dir <- file.path(output_dir, "tables")

figure_dir <- file.path(output_dir, "figures")

dir.create(table_dir, recursive = TRUE, showWarnings = FALSE)

dir.create(figure_dir, recursive = TRUE, showWarnings = FALSE)

set.seed(20260906)

bootstrap_replicates <- 10000L

permutation_replicates <- 10000L

arm_order <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", 
    "Advanced System Prompt + RAG")

advanced_arms <- c("Advanced System Prompt", "Advanced System Prompt + MCP", "Advanced System Prompt + RAG")

control_arms <- c("No Scaffold", "Basic Prompt")

metric_info <- tibble::tribble(~metric, ~outcome, ~short_label, ~units, ~direction_note, "fkgl", "Flesch-Kincaid Grade Level", 
    "FKGL", "grade level", "Lower values indicate easier reading", "smog", "SMOG grade level", "SMOG", 
    "grade level", "Lower values indicate easier reading", "gpt2_perplexity", "GPT-2 perplexity", "GPT-2 perplexity", 
    "perplexity", "Lower values indicate greater predictability under GPT-2", "word_count", "Response word count", 
    "Word count", "words", "Lower values indicate shorter responses", "mtld", "Lexical diversity (MTLD)", 
    "MTLD", "MTLD units", "Higher values indicate greater lexical diversity", "clinical_concepts_per_100_words", 
    "Clinical concept density", "Clinical concepts per 100 words", "mentions per 100 words", "Higher values indicate more included UMLS-linked mentions per 100 words")

correlation_metrics <- c(metric_info$metric, "gpt2_token_count")

correlation_labels <- c(fkgl = "FKGL", smog = "SMOG", gpt2_perplexity = "GPT-2 perplexity", word_count = "Word count", 
    mtld = "MTLD", clinical_concepts_per_100_words = "Concept density", gpt2_token_count = "GPT-2 tokens")

d <- arrange(mutate(read_csv(input_file, show_col_types = FALSE), vignette = as.integer(vignette), condition = factor(condition, 
    levels = arm_order), task = factor(task, levels = c("Diagnosis", "Treatment"))), vignette, condition)

stopifnot(nrow(d) == 100L)

stopifnot(all(table(d$vignette) == 5L))

stopifnot(all(table(d$condition) == 20L))

stopifnot(!anyNA(d[, metric_info$metric]))

format_p <- function(p) {
    ifelse(is.na(p), "NA", ifelse(p < 0.001, "<0.001", sprintf("%.3f", p)))
}

format_num <- function(x, digits = 2) {
    ifelse(is.na(x), "NA", sprintf(paste0("%.", digits, "f"), x))
}

rank_biserial <- function(diff) {
    nz <- diff[is.finite(diff) & diff != 0]
    if (length(nz) == 0L) 
        return(0)
    ranks <- rank(abs(nz), ties.method = "average")
    (sum(ranks[nz > 0]) - sum(ranks[nz < 0]))/sum(ranks)
}

bootstrap_effect_ci <- function(diff, method, B = bootstrap_replicates) {
    n <- length(diff)
    values <- replicate(B, {
        draw <- diff[sample.int(n, n, replace = TRUE)]
        if (method == "parametric") {
            denominator <- sd(draw)
            ifelse(is.finite(denominator) && denominator > 0, mean(draw)/denominator, NA_real_)
        }
        else {
            rank_biserial(draw)
        }
    })
    as.numeric(quantile(values[is.finite(values)], c(0.025, 0.975), names = FALSE, type = 6))
}

descriptive <- select(left_join(bind_rows(lapply(metric_info$metric, function(metric) {
    mutate(summarise(group_by(d, condition), n = n(), mean = mean(.data[[metric]]), sd = sd(.data[[metric]]), 
        median = median(.data[[metric]]), q1 = quantile(.data[[metric]], 0.25, names = FALSE), q3 = quantile(.data[[metric]], 
            0.75, names = FALSE), minimum = min(.data[[metric]]), maximum = max(.data[[metric]]), .groups = "drop"), 
        metric = metric, .before = 1)
})), metric_info, by = "metric"), metric, outcome, short_label, units, condition, n, mean, sd, median, 
    q1, q3, minimum, maximum)

normality_by_condition <- bind_rows(lapply(metric_info$metric, function(metric) {
    mutate(summarise(group_by(d, condition), W = unname(shapiro.test(.data[[metric]])$statistic), p = shapiro.test(.data[[metric]])$p.value, 
        .groups = "drop"), metric = metric, .before = 1)
}))

residual_normality <- mutate(bind_rows(lapply(metric_info$metric, function(metric) {
    fit <- lm(reformulate(c("condition", "factor(vignette)"), response = metric), data = d)
    result <- shapiro.test(residuals(fit))
    tibble(metric = metric, residual_W = unname(result$statistic), residual_p = result$p.value)
})), selected_test = ifelse(residual_p > 0.05, "Repeated-measures ANOVA", "Friedman test"))

omnibus_rows <- list()

for (metric in metric_info$metric) {
    normality_p <- residual_normality$residual_p[residual_normality$metric == metric]
    if (normality_p > 0.05) {
        analysis <- anova_test(data = d, dv = !!rlang::sym(metric), wid = vignette, within = condition, 
            effect.size = "ges")
        base <- analysis$ANOVA[1, ]
        mauchly <- analysis[["Mauchly's Test for Sphericity"]][1, ]
        correction <- analysis[["Sphericity Corrections"]][1, ]
        violated <- is.finite(mauchly$p) && mauchly$p < 0.05
        if (violated) {
            dfs <- as.numeric(strsplit(correction[["DF[GG]"]], ", ")[[1]])
            df1 <- dfs[1]
            df2 <- dfs[2]
            p_value <- correction[["p[GG]"]]
            correction_label <- "Greenhouse-Geisser"
        }
        else {
            df1 <- base$DFn
            df2 <- base$DFd
            p_value <- base$p
            correction_label <- "None"
        }
        omnibus_rows[[metric]] <- tibble(metric = metric, residual_shapiro_W = residual_normality$residual_W[residual_normality$metric == 
            metric], residual_shapiro_p = normality_p, test = "Repeated-measures ANOVA", statistic_name = "F", 
            statistic = base$F, df1 = df1, df2 = df2, p = p_value, effect_name = "Generalized eta-squared", 
            effect = base$ges, mauchly_W = mauchly$W, mauchly_p = mauchly$p, sphericity_correction = correction_label, 
            gg_epsilon = correction$GGe)
    }
    else {
        result <- friedman.test(as.formula(paste0(metric, " ~ condition | vignette")), data = d)
        omnibus_rows[[metric]] <- tibble(metric = metric, residual_shapiro_W = residual_normality$residual_W[residual_normality$metric == 
            metric], residual_shapiro_p = normality_p, test = "Friedman test", statistic_name = "Chi-squared", 
            statistic = unname(result$statistic), df1 = unname(result$parameter), df2 = NA_real_, p = result$p.value, 
            effect_name = "Kendall's W", effect = unname(result$statistic)/(20 * (5 - 1)), mauchly_W = NA_real_, 
            mauchly_p = NA_real_, sphericity_correction = "Not applicable", gg_epsilon = NA_real_)
    }
}

omnibus <- select(mutate(left_join(bind_rows(omnibus_rows), metric_info, by = "metric"), p_holm_six_outcomes = p.adjust(p, 
    method = "holm"), significant_holm_six = p_holm_six_outcomes < 0.05, result_display = ifelse(test == 
    "Repeated-measures ANOVA", sprintf("F(%.2f, %.2f) = %.2f; Holm p %s; generalized eta-squared = %.3f", 
    df1, df2, statistic, ifelse(p_holm_six_outcomes < 0.001, "< 0.001", paste0("= ", sprintf("%.3f", 
        p_holm_six_outcomes))), effect), sprintf("Friedman chi-squared(%d) = %.2f; Holm p %s; Kendall's W = %.3f", 
    as.integer(df1), statistic, ifelse(p_holm_six_outcomes < 0.001, "< 0.001", paste0("= ", sprintf("%.3f", 
        p_holm_six_outcomes))), effect))), metric, outcome, short_label, units, direction_note, everything())

pair_definitions <- setNames(as_tibble(t(combn(arm_order, 2)), .name_repair = "minimal"), c("group2", 
    "group1"))

pairwise_rows <- list()

row_index <- 1L

for (metric in metric_info$metric) {
    selected_test <- omnibus$test[omnibus$metric == metric]
    for (i in seq_len(nrow(pair_definitions))) {
        group1 <- pair_definitions$group1[i]
        group2 <- pair_definitions$group2[i]
        paired <- arrange(pivot_wider(select(filter(d, condition %in% c(group1, group2)), vignette, condition, 
            all_of(metric)), names_from = condition, values_from = all_of(metric)), vignette)
        x <- paired[[group1]]
        y <- paired[[group2]]
        differences <- x - y
        set.seed(20260906 + row_index)
        if (selected_test == "Repeated-measures ANOVA") {
            result <- t.test(differences, mu = 0)
            estimate <- mean(differences)
            conf_low <- result$conf.int[1]
            conf_high <- result$conf.int[2]
            effect <- estimate/sd(differences)
            effect_ci <- bootstrap_effect_ci(differences, "parametric")
            effect_name <- "Cohen's dz"
            test_name <- "Paired t-test"
            statistic <- unname(result$statistic)
            estimate_name <- "Mean paired difference"
            raw_p <- result$p.value
        }
        else {
            nonzero <- differences[differences != 0]
            exact_possible <- length(nonzero) == length(differences) && !anyDuplicated(abs(nonzero)) && 
                length(nonzero) <= 50
            result <- suppressWarnings(wilcox.test(differences, mu = 0, exact = exact_possible, correct = FALSE))
            interval <- suppressWarnings(wilcox.test(differences, mu = 0, exact = FALSE, correct = FALSE, 
                conf.int = TRUE, conf.level = 0.95))
            estimate <- ifelse(length(interval$estimate), unname(interval$estimate), median(differences))
            conf_low <- interval$conf.int[1]
            conf_high <- interval$conf.int[2]
            effect <- rank_biserial(differences)
            effect_ci <- bootstrap_effect_ci(differences, "nonparametric")
            effect_name <- "Matched-pairs rank-biserial r"
            test_name <- ifelse(exact_possible, "Exact paired Wilcoxon signed-rank test", "Paired Wilcoxon signed-rank test")
            statistic <- unname(result$statistic)
            estimate_name <- "Hodges-Lehmann paired shift"
            raw_p <- result$p.value
        }
        pairwise_rows[[row_index]] <- tibble(metric = metric, group1 = group1, group2 = group2, comparison = paste(group1, 
            "minus", group2), n_pairs = length(differences), test = test_name, statistic = statistic, 
            estimate_name = estimate_name, estimate = estimate, conf_low = conf_low, conf_high = conf_high, 
            effect_name = effect_name, effect = effect, effect_conf_low = effect_ci[1], effect_conf_high = effect_ci[2], 
            p = raw_p, group1_higher_n = sum(differences > 0), tied_n = sum(differences == 0), group2_higher_n = sum(differences < 
                0))
        row_index <- row_index + 1L
    }
}

pairwise_all <- select(left_join(mutate(ungroup(mutate(group_by(bind_rows(pairwise_rows), metric), p_holm_within_outcome = p.adjust(p, 
    method = "holm"))), p_holm_all_60 = p.adjust(p, method = "holm"), significant_holm_all_60 = p_holm_all_60 < 
    0.05, prespecified_advanced_vs_control = group1 %in% advanced_arms & group2 %in% control_arms), metric_info, 
    by = "metric"), metric, outcome, short_label, units, direction_note, everything())

pairwise_all$p_holm_prespecified_36 <- NA_real_

planned_idx <- which(pairwise_all$prespecified_advanced_vs_control)

pairwise_all$p_holm_prespecified_36[planned_idx] <- p.adjust(pairwise_all$p[planned_idx], method = "holm")

pairwise_all$significant_holm_prespecified_36 <- !is.na(pairwise_all$p_holm_prespecified_36) & pairwise_all$p_holm_prespecified_36 < 
    0.05

pairwise_planned <- arrange(mutate(filter(pairwise_all, prespecified_advanced_vs_control), advanced_arm = group1, 
    control_arm = group2, comparison_display = paste(advanced_arm, "vs", control_arm), estimate_ci = sprintf("%.2f (%.2f to %.2f)", 
        estimate, conf_low, conf_high), effect_ci = sprintf("%.2f (%.2f to %.2f)", effect, effect_conf_low, 
        effect_conf_high), p_display = format_p(p_holm_prespecified_36), direction = case_when(estimate > 
        0 ~ paste(advanced_arm, "higher"), estimate < 0 ~ paste(advanced_arm, "lower"), TRUE ~ "No paired difference")), 
    match(metric, metric_info$metric), match(advanced_arm, advanced_arms), match(control_arm, control_arms))

centered_rank_data <- select(d, vignette, all_of(correlation_metrics))

for (metric in correlation_metrics) {
    ranked <- rank(centered_rank_data[[metric]], ties.method = "average")
    centered_rank_data[[metric]] <- ranked - ave(ranked, centered_rank_data$vignette, FUN = mean)
}

cluster_correlation_ci <- function(x, y, vignette, B = bootstrap_replicates) {
    ids <- sort(unique(vignette))
    values <- replicate(B, {
        sampled_ids <- sample(ids, length(ids), replace = TRUE)
        sampled_rows <- unlist(lapply(sampled_ids, function(id) which(vignette == id)), use.names = FALSE)
        suppressWarnings(cor(x[sampled_rows], y[sampled_rows], method = "pearson"))
    })
    as.numeric(quantile(values[is.finite(values)], c(0.025, 0.975), names = FALSE, type = 6))
}

within_vignette_permutation_p <- function(x, y, vignette, observed, B = permutation_replicates) {
    blocks <- split(seq_along(vignette), vignette)
    exceed <- 0L
    for (b in seq_len(B)) {
        y_perm <- y
        for (idx in blocks) y_perm[idx] <- sample(y[idx], length(idx), replace = FALSE)
        permuted <- suppressWarnings(cor(x, y_perm, method = "pearson"))
        if (is.finite(permuted) && abs(permuted) >= abs(observed) - 1e-12) 
            exceed <- exceed + 1L
    }
    (exceed + 1)/(B + 1)
}

correlation_pairs <- setNames(as_tibble(t(combn(correlation_metrics, 2)), .name_repair = "minimal"), 
    c("metric_x", "metric_y"))

correlation_rows <- vector("list", nrow(correlation_pairs))

for (i in seq_len(nrow(correlation_pairs))) {
    metric_x <- correlation_pairs$metric_x[i]
    metric_y <- correlation_pairs$metric_y[i]
    x <- centered_rank_data[[metric_x]]
    y <- centered_rank_data[[metric_y]]
    observed <- cor(x, y, method = "pearson")
    set.seed(20261906 + i)
    interval <- cluster_correlation_ci(x, y, centered_rank_data$vignette)
    set.seed(20262906 + i)
    perm_p <- within_vignette_permutation_p(x, y, centered_rank_data$vignette, observed)
    pooled <- suppressWarnings(cor.test(d[[metric_x]], d[[metric_y]], method = "spearman", exact = FALSE))
    correlation_rows[[i]] <- tibble(metric_x = metric_x, metric_y = metric_y, outcome_x = unname(correlation_labels[metric_x]), 
        outcome_y = unname(correlation_labels[metric_y]), within_vignette_rank_r = observed, cluster_bootstrap_conf_low = interval[1], 
        cluster_bootstrap_conf_high = interval[2], permutation_p = perm_p, pooled_spearman_rho = unname(pooled$estimate), 
        pooled_spearman_p = pooled$p.value)
}

correlations <- mutate(bind_rows(correlation_rows), permutation_p_holm_21 = p.adjust(permutation_p, method = "holm"), 
    pooled_spearman_p_holm_21 = p.adjust(pooled_spearman_p, method = "holm"))

analysis_lookup <- select(omnibus, metric, test)

table1 <- select(arrange(pivot_wider(select(mutate(left_join(descriptive, analysis_lookup, by = "metric"), 
    summary_measure = ifelse(test == "Repeated-measures ANOVA", "Mean (SD)", "Median [IQR]"), display = ifelse(test == 
        "Repeated-measures ANOVA", sprintf("%.2f (%.2f)", mean, sd), sprintf("%.2f [%.2f-%.2f]", median, 
        q1, q3))), metric, Outcome = outcome, Units = units, `Summary measure` = summary_measure, condition, 
    display), names_from = condition, values_from = display), match(metric, metric_info$metric)), -metric)

table2 <- transmute(arrange(omnibus, match(metric, metric_info$metric)), Outcome = outcome, `Selected omnibus test` = test, 
    `Residual Shapiro-Wilk p` = format_p(residual_shapiro_p), Statistic = sprintf("%s = %.2f", statistic_name, 
        statistic), df = ifelse(is.na(df2), sprintf("%.0f", df1), sprintf("%.2f, %.2f", df1, df2)), `Unadjusted p` = format_p(p), 
    `Holm-adjusted p` = format_p(p_holm_six_outcomes), `Effect size` = sprintf("%s = %.3f", effect_name, 
        effect), `Sphericity correction` = sphericity_correction)

table3 <- transmute(pairwise_planned, Outcome = outcome, Comparison = comparison_display, `Paired difference (95% CI)` = estimate_ci, 
    `Test statistic` = sprintf("%.2f", statistic), `Unadjusted p` = format_p(p), `Holm-adjusted p` = p_display, 
    `Effect size (95% bootstrap CI)` = effect_ci, `Effect-size measure` = effect_name, Direction = direction)

table4 <- transmute(filter(correlations, metric_x != "gpt2_token_count", metric_y != "gpt2_token_count"), 
    `Metric 1` = outcome_x, `Metric 2` = outcome_y, `Within-vignette rank r (95% cluster-bootstrap CI)` = sprintf("%.2f (%.2f to %.2f)", 
        within_vignette_rank_r, cluster_bootstrap_conf_low, cluster_bootstrap_conf_high), `Permutation p` = format_p(permutation_p), 
    `Holm-adjusted permutation p` = format_p(permutation_p_holm_21), `Pooled Spearman rho (supplementary)` = sprintf("%.2f", 
        pooled_spearman_rho))

write_csv(descriptive, file.path(table_dir, "nlp_descriptive_statistics.csv"))

write_csv(normality_by_condition, file.path(table_dir, "nlp_normality_by_condition.csv"))

write_csv(residual_normality, file.path(table_dir, "nlp_residual_normality.csv"))

write_csv(omnibus, file.path(table_dir, "nlp_omnibus_tests.csv"))

write_csv(pairwise_all, file.path(table_dir, "nlp_all_pairwise_comparisons.csv"))

write_csv(pairwise_planned, file.path(table_dir, "nlp_prespecified_advanced_vs_control.csv"))

write_csv(correlations, file.path(table_dir, "nlp_exploratory_correlations.csv"))

write_csv(pairwise_all, file.path(table_dir, "nlp_pairwise_comparisons.csv"))

write_csv(select(pairwise_all, metric, outcome, comparison, effect_name, effect, effect_conf_low, effect_conf_high), 
    file.path(table_dir, "nlp_effect_sizes.csv"))

write_csv(correlations, file.path(table_dir, "nlp_correlations.csv"))

write_csv(table1, file.path(table_dir, "manuscript_table1_descriptive.csv"))

write_csv(table2, file.path(table_dir, "manuscript_table2_omnibus.csv"))

write_csv(table3, file.path(table_dir, "manuscript_table3_advanced_vs_control.csv"))

write_csv(table4, file.path(table_dir, "manuscript_table4_exploratory_correlations.csv"))

palette <- c(`No Scaffold` = "#4D4D4D", `Basic Prompt` = "#4E79A7", `Advanced System Prompt` = "#59A14F", 
    `Advanced System Prompt + MCP` = "#F28E2B", `Advanced System Prompt + RAG` = "#B07AA1")

short_arms <- c(`No Scaffold` = "No scaffold", `Basic Prompt` = "Basic", `Advanced System Prompt` = "Advanced", 
    `Advanced System Prompt + MCP` = "Advanced + MCP", `Advanced System Prompt + RAG` = "Advanced + RAG")

plot_data <- mutate(left_join(pivot_longer(select(d, vignette, condition, all_of(metric_info$metric)), 
    cols = all_of(metric_info$metric), names_to = "metric", values_to = "value"), metric_info, by = "metric"), 
    condition_short = factor(unname(short_arms[as.character(condition)]), levels = unname(short_arms)))

make_paired_panel <- function(metric) {
    panel <- filter(plot_data, .data$metric == .env$metric)
    title <- metric_info$short_label[metric_info$metric == metric]
    units <- metric_info$units[metric_info$metric == metric]
    p_adj <- omnibus$p_holm_six_outcomes[omnibus$metric == metric]
    ggplot(panel, aes(x = condition_short, y = value, group = vignette)) + geom_line(color = "#BDBDBD", 
        linewidth = 0.3, alpha = 0.55) + geom_boxplot(aes(fill = condition, group = condition_short), 
        width = 0.52, alpha = 0.42, outlier.shape = NA, color = "#333333", linewidth = 0.38) + geom_point(aes(color = condition), 
        position = position_jitter(width = 0.055, height = 0), size = 1.25, alpha = 0.76) + annotate("text", 
        x = 1, y = Inf, label = paste0("Holm p ", format_p(p_adj)), hjust = 0, vjust = 1.25, size = 3) + 
        scale_fill_manual(values = palette, guide = "none") + scale_color_manual(values = palette, guide = "none") + 
        scale_y_continuous(expand = expansion(mult = c(0.06, 0.16))) + labs(title = title, x = NULL, 
        y = units) + theme_classic(base_family = "Helvetica", base_size = 9) + theme(plot.title = element_text(face = "bold", 
        size = 10), axis.text.x = element_text(angle = 25, hjust = 1, color = "#222222", size = 7.5), 
        axis.text.y = element_text(color = "#222222"), plot.margin = margin(5, 8, 7, 5))
}

figure1 <- wrap_plots(lapply(metric_info$metric, make_paired_panel), ncol = 2) + plot_annotation(theme = theme(plot.background = element_rect(fill = "white", 
    color = NA)))

ggsave(file.path(figure_dir, "figure1_paired_linguistic_metrics.png"), figure1, width = 7.3, height = 10, 
    units = "in", dpi = 400, bg = "white")

ggsave(file.path(figure_dir, "figure1_paired_linguistic_metrics.pdf"), figure1, width = 7.3, height = 10, 
    units = "in", device = grDevices::pdf, bg = "white")

forest_data <- mutate(pairwise_planned, comparison_short = paste(unname(short_arms[advanced_arm]), "vs", 
    unname(short_arms[control_arm])), comparison_short = factor(comparison_short, levels = rev(unique(comparison_short))))

figure2 <- ggplot(forest_data, aes(x = effect, y = comparison_short)) + geom_vline(xintercept = 0, color = "#777777", 
    linewidth = 0.4, linetype = "dashed") + geom_errorbar(aes(xmin = effect_conf_low, xmax = effect_conf_high, 
    color = advanced_arm), orientation = "y", width = 0.17, linewidth = 0.6) + geom_point(aes(color = advanced_arm), 
    size = 2) + facet_wrap(~short_label, ncol = 2, scales = "free_x") + scale_color_manual(values = palette, 
    guide = "none") + labs(x = "Standardized paired effect (advanced minus control)", y = NULL) + theme_classic(base_family = "Helvetica", 
    base_size = 9) + theme(strip.text = element_text(face = "bold"), axis.text.y = element_text(size = 7.5), 
    panel.spacing = unit(1, "lines"), plot.margin = margin(8, 10, 8, 8))

ggsave(file.path(figure_dir, "figure2_advanced_vs_control_effects.png"), figure2, width = 7.3, height = 9, 
    units = "in", dpi = 400, bg = "white")

ggsave(file.path(figure_dir, "figure2_advanced_vs_control_effects.pdf"), figure2, width = 7.3, height = 9, 
    units = "in", device = grDevices::pdf, bg = "white")

heat_labels <- unname(correlation_labels[metric_info$metric])

heat <- mutate(bind_rows(transmute(filter(correlations, metric_x %in% metric_info$metric, metric_y %in% 
    metric_info$metric), metric_x = outcome_x, metric_y = outcome_y, value = within_vignette_rank_r), 
    transmute(filter(correlations, metric_x %in% metric_info$metric, metric_y %in% metric_info$metric), 
        metric_x = outcome_y, metric_y = outcome_x, value = within_vignette_rank_r), tibble(metric_x = heat_labels, 
        metric_y = heat_labels, value = 1)), metric_x = factor(metric_x, levels = heat_labels), metric_y = factor(metric_y, 
    levels = rev(heat_labels)))

figure3 <- ggplot(heat, aes(x = metric_x, y = metric_y, fill = value)) + geom_tile(color = "white", linewidth = 0.7) + 
    geom_text(aes(label = sprintf("%.2f", value)), size = 3, color = "#1F1F1F") + scale_fill_gradient2(low = "#3B6FB6", 
    mid = "white", high = "#C84A43", midpoint = 0, limits = c(-1, 1), name = "Rank r") + coord_equal() + 
    labs(x = NULL, y = NULL) + theme_minimal(base_family = "Helvetica", base_size = 9) + theme(panel.grid = element_blank(), 
    axis.text.x = element_text(angle = 40, hjust = 1), legend.position = "right", plot.margin = margin(8, 
        12, 8, 8))

ggsave(file.path(figure_dir, "figure3_within_vignette_correlation_heatmap.png"), figure3, width = 7.3, 
    height = 6.4, units = "in", dpi = 400, bg = "white")

ggsave(file.path(figure_dir, "figure3_within_vignette_correlation_heatmap.pdf"), figure3, width = 7.3, 
    height = 6.4, units = "in", device = grDevices::pdf, bg = "white")

relationship_pairs <- tibble::tribble(~metric_x, ~metric_y, ~panel_title, "word_count", "fkgl", "Word count and FKGL", 
    "mtld", "gpt2_perplexity", "MTLD and GPT-2 perplexity", "clinical_concepts_per_100_words", "fkgl", 
    "Concept density and FKGL", "clinical_concepts_per_100_words", "gpt2_perplexity", "Concept density and GPT-2 perplexity")

make_relationship_panel <- function(metric_x, metric_y, panel_title) {
    x <- centered_rank_data[[metric_x]]
    y <- centered_rank_data[[metric_y]]
    plot_frame <- tibble(x = x, y = y, condition = d$condition)
    r_value <- pull(filter(correlations, (metric_x == .env$metric_x & metric_y == .env$metric_y) | (metric_x == 
        .env$metric_y & metric_y == .env$metric_x)), within_vignette_rank_r)
    ggplot(plot_frame, aes(x = x, y = y, color = condition)) + geom_hline(yintercept = 0, color = "#D0D0D0", 
        linewidth = 0.3) + geom_vline(xintercept = 0, color = "#D0D0D0", linewidth = 0.3) + geom_point(alpha = 0.68, 
        size = 1.5) + geom_smooth(method = "lm", formula = y ~ x, se = FALSE, color = "#222222", linewidth = 0.6) + 
        annotate("text", x = -Inf, y = Inf, label = sprintf("Within-vignette rank r = %.2f", r_value), 
            hjust = -0.05, vjust = 1.25, size = 3) + scale_color_manual(values = palette, guide = "none") + 
        labs(title = panel_title, x = paste(correlation_labels[metric_x], "centered rank"), y = paste(correlation_labels[metric_y], 
            "centered rank")) + theme_classic(base_family = "Helvetica", base_size = 9) + theme(plot.title = element_text(face = "bold", 
        size = 10))
}

relationship_plots <- lapply(seq_len(nrow(relationship_pairs)), function(i) {
    make_relationship_panel(relationship_pairs$metric_x[i], relationship_pairs$metric_y[i], relationship_pairs$panel_title[i])
})

figure4 <- wrap_plots(relationship_plots, ncol = 2)

ggsave(file.path(figure_dir, "figure4_exploratory_metric_relationships.png"), figure4, width = 7.3, height = 6.8, 
    units = "in", dpi = 400, bg = "white")

ggsave(file.path(figure_dir, "figure4_exploratory_metric_relationships.pdf"), figure4, width = 7.3, height = 6.8, 
    units = "in", device = grDevices::pdf, bg = "white")

captions <- c("Figure 1. Linguistic characteristics across CASSIE prompting conditions. Each line connects the five responses generated for the same vignette (20 vignettes; 100 responses). Boxes show medians and interquartile ranges, and points show individual responses. Omnibus p values were Holm-adjusted across six principal outcomes. Clinical concept density is based on automatically included UMLS-linked mentions and requires confirmation after clinician adjudication.", 
    "", "Figure 2. Advanced-versus-control standardized paired effects for linguistic outcomes. Points show Cohen's dz or matched-pairs rank-biserial r, selected according to the outcome-level inferential method; bars show 95% bootstrap confidence intervals. Effects are calculated as advanced minus control. Positive and negative values indicate higher and lower metric values, respectively, and should not be interpreted as clinical superiority.", 
    "", "Figure 3. Exploratory within-vignette rank correlations among linguistic metrics. Correlations were calculated after global midranks were centered within vignette, preserving the repeated-measures structure. GPT-2 perplexity and token count describe behavior under the GPT-2 reference tokenizer/model and do not measure clinical quality.", 
    "", "Figure 4. Selected exploratory relationships among linguistic metrics. Axes show global midranks centered within vignette; therefore, the panels visualize within-vignette rather than pooled between-vignette associations. Lines are unadjusted linear summaries of the centered ranks.")

writeLines(captions, file.path(figure_dir, "figure_captions.txt"))

session <- capture.output(sessionInfo())

writeLines(session, file.path(output_dir, "r_session_info.txt"))

cat("Integrated NLP inference complete.\n")

print(select(omnibus, outcome, test, statistic, df1, df2, p, p_holm_six_outcomes, effect_name, effect), 
    n = Inf)

cat("\nPrespecified comparisons significant after Holm correction across 36 tests:\n")

print(select(filter(pairwise_planned, significant_holm_prespecified_36), outcome, comparison_display, 
    estimate, effect, p_holm_prespecified_36), n = Inf)
