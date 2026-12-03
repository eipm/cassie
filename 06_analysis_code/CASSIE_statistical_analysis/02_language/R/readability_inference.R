# CASSIE Readability and GPT2 perplexity inference.
# Status: Earlier three outcome analysis.

suppressPackageStartupMessages({
    library(dplyr)
    library(tidyr)
    library(readr)
    library(ggplot2)
    library(rstatix)
    library(patchwork)
})

input_file <- "data/transcript_metrics.csv"

output_dir <- "results/readability"

dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

dir.create(file.path(output_dir, "figures"), recursive = TRUE, showWarnings = FALSE)

dir.create(file.path(output_dir, "tables"), recursive = TRUE, showWarnings = FALSE)

arm_order <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", 
    "Advanced System Prompt + RAG")

metric_info <- tibble::tribble(~metric, ~outcome, ~short_label, ~analysis, ~summary_type, ~effect_label, 
    "fkgl", "Flesch–Kincaid Grade Level", "FKGL", "Repeated-measures ANOVA", "Mean (SD)", "Cohen's dz", 
    "smog", "SMOG grade level", "SMOG", "Repeated-measures ANOVA", "Mean (SD)", "Cohen's dz", "gpt2_perplexity", 
    "GPT-2 perplexity", "GPT-2 perplexity", "Friedman test", "Median [IQR]", "Matched-pairs rank-biserial r")

d <- mutate(read_csv(input_file, show_col_types = FALSE), vignette = as.integer(vignette), condition = factor(condition, 
    levels = arm_order), task = factor(task, levels = c("Diagnosis", "Treatment")))

stopifnot(nrow(d) == 100L)

stopifnot(all(table(d$vignette) == 5L))

stopifnot(all(table(d$condition) == 20L))

format_p <- function(p) {
    ifelse(p < 0.001, "<0.001", sprintf("%.3f", p))
}

format_mean_sd <- function(x) sprintf("%.2f (%.2f)", mean(x), sd(x))

format_median_iqr <- function(x) {
    qs <- quantile(x, c(0.25, 0.5, 0.75), names = FALSE, type = 7)
    sprintf("%.2f [%.2f–%.2f]", qs[2], qs[1], qs[3])
}

descriptive <- bind_rows(lapply(seq_len(nrow(metric_info)), function(i) {
    metric <- metric_info$metric[i]
    mutate(summarise(group_by(d, condition), n = n(), mean = mean(.data[[metric]]), sd = sd(.data[[metric]]), 
        median = median(.data[[metric]]), q1 = quantile(.data[[metric]], 0.25, names = FALSE), q3 = quantile(.data[[metric]], 
            0.75, names = FALSE), .groups = "drop"), metric = metric, outcome = metric_info$outcome[i], 
        summary_type = metric_info$summary_type[i], display = if (metric_info$summary_type[i] == "Mean (SD)") {
            sprintf("%.2f (%.2f)", mean, sd)
        }
        else {
            sprintf("%.2f [%.2f–%.2f]", median, q1, q3)
        }, .before = 1)
}))

normality_by_condition <- select(left_join(bind_rows(lapply(metric_info$metric, function(metric) {
    mutate(summarise(group_by(d, condition), W = unname(shapiro.test(.data[[metric]])$statistic), p = shapiro.test(.data[[metric]])$p.value, 
        .groups = "drop"), metric = metric, .before = 1)
})), select(metric_info, metric, outcome), by = "metric"), metric, outcome, condition, W, p)

residual_normality <- select(left_join(bind_rows(lapply(metric_info$metric, function(metric) {
    fit <- lm(reformulate(c("condition", "factor(vignette)"), response = metric), data = d)
    test <- shapiro.test(residuals(fit))
    tibble(metric = metric, residual_W = unname(test$statistic), residual_p = test$p.value)
})), select(metric_info, metric, outcome), by = "metric"), metric, outcome, residual_W, residual_p)

anova_results <- list()

omnibus_rows <- list()

for (metric in c("fkgl", "smog")) {
    analysis <- anova_test(data = d, dv = !!rlang::sym(metric), wid = vignette, within = condition, effect.size = "ges")
    anova_results[[metric]] <- analysis
    base <- analysis$ANOVA[1, ]
    mauchly <- analysis[["Mauchly's Test for Sphericity"]][1, ]
    corrections <- analysis[["Sphericity Corrections"]][1, ]
    violated <- is.finite(mauchly$p) && mauchly$p < 0.05
    if (violated) {
        dfs <- as.numeric(strsplit(corrections[["DF[GG]"]], ", ")[[1]])
        df1 <- dfs[1]
        df2 <- dfs[2]
        p_value <- corrections[["p[GG]"]]
        correction <- "Greenhouse–Geisser"
    }
    else {
        df1 <- base$DFn
        df2 <- base$DFd
        p_value <- base$p
        correction <- "None"
    }
    omnibus_rows[[metric]] <- tibble(metric = metric, test = "Repeated-measures ANOVA", statistic_name = "F", 
        statistic = base$F, df1 = df1, df2 = df2, p = p_value, effect_name = "Generalized eta-squared", 
        effect = base$ges, mauchly_W = mauchly$W, mauchly_p = mauchly$p, sphericity_correction = correction, 
        gg_epsilon = corrections$GGe)
}

friedman <- friedman.test(gpt2_perplexity ~ condition | vignette, data = d)

omnibus_rows[["gpt2_perplexity"]] <- tibble(metric = "gpt2_perplexity", test = "Friedman test", statistic_name = "Chi-squared", 
    statistic = unname(friedman$statistic), df1 = unname(friedman$parameter), df2 = NA_real_, p = friedman$p.value, 
    effect_name = "Kendall's W", effect = unname(friedman$statistic)/(20 * (5 - 1)), mauchly_W = NA_real_, 
    mauchly_p = NA_real_, sphericity_correction = "Not applicable", gg_epsilon = NA_real_)

omnibus <- select(mutate(left_join(bind_rows(omnibus_rows), select(metric_info, metric, outcome, short_label), 
    by = "metric"), p_holm_3_outcomes = p.adjust(p, method = "holm"), result_display = ifelse(test == 
    "Repeated-measures ANOVA", sprintf("F(%.0f, %.0f)=%.2f; p%s; ges=%.3f", df1, df2, statistic, ifelse(p_holm_3_outcomes < 
    0.001, "<0.001", paste0("=", sprintf("%.3f", p_holm_3_outcomes))), effect), sprintf("Friedman chi-squared(%.0f)=%.2f; p%s; Kendall's W=%.3f", 
    df1, statistic, ifelse(p_holm_3_outcomes < 0.001, "<0.001", paste0("=", sprintf("%.3f", p_holm_3_outcomes))), 
    effect))), metric, outcome, short_label, everything())

pair_definitions <- as_tibble(setNames(as.data.frame(t(combn(arm_order, 2)), stringsAsFactors = FALSE), 
    c("group2", "group1")))

pairwise_rows <- list()

row_index <- 1L

for (metric in metric_info$metric) {
    method <- metric_info$analysis[metric_info$metric == metric]
    for (i in seq_len(nrow(pair_definitions))) {
        group1 <- pair_definitions$group1[i]
        group2 <- pair_definitions$group2[i]
        paired <- arrange(pivot_wider(select(filter(d, condition %in% c(group1, group2)), vignette, condition, 
            all_of(metric)), names_from = condition, values_from = all_of(metric)), vignette)
        x <- paired[[group1]]
        y <- paired[[group2]]
        differences <- x - y
        if (method == "Repeated-measures ANOVA") {
            test <- t.test(x, y, paired = TRUE)
            estimate <- mean(differences)
            conf_low <- test$conf.int[1]
            conf_high <- test$conf.int[2]
            effect <- estimate/sd(differences)
            effect_name <- "Cohen's dz"
            test_name <- "Paired t-test"
            statistic <- unname(test$statistic)
            estimate_name <- "Mean paired difference"
            raw_p <- test$p.value
        }
        else {
            nonzero <- differences[differences != 0]
            absolute_ranks <- rank(abs(nonzero), ties.method = "average")
            w_plus <- sum(absolute_ranks[nonzero > 0])
            w_minus <- sum(absolute_ranks[nonzero < 0])
            effect <- (w_plus - w_minus)/(w_plus + w_minus)
            exact_possible <- length(nonzero) <= 50 && !anyDuplicated(abs(nonzero)) && length(nonzero) == 
                length(differences)
            test <- suppressWarnings(wilcox.test(x, y, paired = TRUE, exact = exact_possible, correct = FALSE, 
                conf.int = FALSE))
            interval <- suppressWarnings(wilcox.test(x, y, paired = TRUE, exact = FALSE, correct = FALSE, 
                conf.int = TRUE, conf.level = 0.95))
            estimate <- unname(interval$estimate)
            conf_low <- interval$conf.int[1]
            conf_high <- interval$conf.int[2]
            effect_name <- "Matched-pairs rank-biserial r"
            test_name <- ifelse(exact_possible, "Exact paired Wilcoxon signed-rank test", "Paired Wilcoxon signed-rank test")
            statistic <- unname(test$statistic)
            estimate_name <- "Hodges–Lehmann paired shift"
            raw_p <- test$p.value
        }
        pairwise_rows[[row_index]] <- tibble(metric = metric, group1 = group1, group2 = group2, comparison = paste(group1, 
            "vs", group2), n_pairs = length(differences), test = test_name, statistic = statistic, estimate_name = estimate_name, 
            estimate = estimate, conf_low = conf_low, conf_high = conf_high, effect_name = effect_name, 
            effect = effect, p = raw_p, group1_higher_n = sum(differences > 0), tied_n = sum(differences == 
                0), group2_higher_n = sum(differences < 0))
        row_index <- row_index + 1L
    }
}

pairwise_all <- select(left_join(mutate(ungroup(mutate(group_by(bind_rows(pairwise_rows), metric), p_holm_within_outcome = p.adjust(p, 
    method = "holm"))), p_holm_all_30 = p.adjust(p, method = "holm"), significant_holm_all_30 = p_holm_all_30 < 
    0.05), select(metric_info, metric, outcome, short_label), by = "metric"), metric, outcome, short_label, 
    everything())

advanced_arms <- c("Advanced System Prompt", "Advanced System Prompt + MCP", "Advanced System Prompt + RAG")

control_arms <- c("No Scaffold", "Basic Prompt")

pairwise_planned <- mutate(filter(pairwise_all, group1 %in% advanced_arms, group2 %in% control_arms), 
    estimate_ci = sprintf("%.2f (%.2f to %.2f)", estimate, conf_low, conf_high), effect_display = sprintf("%.3f", 
        effect), p_display = format_p(p_holm_all_30), direction = case_when(metric %in% c("fkgl", "smog") & 
        estimate < 0 ~ "Advanced arm easier to read", metric %in% c("fkgl", "smog") & estimate > 0 ~ 
        "Advanced arm harder to read", metric == "gpt2_perplexity" & estimate < 0 ~ "Advanced arm more predictable to GPT-2", 
        metric == "gpt2_perplexity" & estimate > 0 ~ "Advanced arm less predictable to GPT-2", TRUE ~ 
            "No directional difference"))

table1 <- select(arrange(left_join(pivot_wider(select(descriptive, outcome, metric, summary_type, condition, 
    display), names_from = condition, values_from = display), select(omnibus, metric, omnibus_test = result_display, 
    omnibus_p_holm = p_holm_3_outcomes), by = "metric"), match(metric, metric_info$metric)), Outcome = outcome, 
    `Summary measure` = summary_type, `No Scaffold`, `Basic Prompt`, `Advanced System Prompt`, `Advanced System Prompt + MCP`, 
    `Advanced System Prompt + RAG`, `Omnibus test and effect size` = omnibus_test)

table2 <- transmute(arrange(pairwise_planned, match(metric, metric_info$metric), match(group1, advanced_arms), 
    match(group2, control_arms)), Outcome = outcome, Comparison = comparison, `Effect estimate (95% CI)` = estimate_ci, 
    `Effect-size measure` = effect_name, `Effect size` = effect_display, `Holm-adjusted p` = p_display, 
    Interpretation = direction)

write_csv(descriptive, file.path(output_dir, "tables", "descriptive_statistics.csv"))

write_csv(normality_by_condition, file.path(output_dir, "tables", "normality_by_condition.csv"))

write_csv(residual_normality, file.path(output_dir, "tables", "residual_normality.csv"))

write_csv(omnibus, file.path(output_dir, "tables", "omnibus_tests.csv"))

write_csv(pairwise_all, file.path(output_dir, "tables", "all_pairwise_tests.csv"))

write_csv(pairwise_planned, file.path(output_dir, "tables", "advanced_vs_control_tests.csv"))

write_csv(table1, file.path(output_dir, "tables", "manuscript_table1.csv"))

write_csv(table2, file.path(output_dir, "tables", "manuscript_table2.csv"))

plot_data <- mutate(left_join(pivot_longer(select(d, vignette, condition, all_of(metric_info$metric)), 
    cols = all_of(metric_info$metric), names_to = "metric", values_to = "value"), select(metric_info, 
    metric, short_label), by = "metric"), condition_short = factor(condition, levels = arm_order, labels = c("No scaffold", 
    "Basic", "Advanced", "Advanced + MCP", "Advanced + RAG")))

plot_palette <- c(`No scaffold` = "#595959", Basic = "#4E79A7", Advanced = "#59A14F", `Advanced + MCP` = "#F28E2B", 
    `Advanced + RAG` = "#B07AA1")

make_panel <- function(metric, panel_title, y_title) {
    panel_data <- filter(plot_data, .data$metric == .env$metric)
    p_adj <- omnibus$p_holm_3_outcomes[omnibus$metric == metric]
    annotation <- paste0("Omnibus Holm-adjusted p ", format_p(p_adj))
    ggplot(panel_data, aes(x = condition_short, y = value, group = vignette)) + geom_line(color = "#B8B8B8", 
        linewidth = 0.35, alpha = 0.65) + geom_boxplot(aes(group = condition_short, fill = condition_short), 
        width = 0.52, alpha = 0.45, outlier.shape = NA, color = "#333333", linewidth = 0.45) + geom_point(aes(color = condition_short), 
        position = position_jitter(width = 0.06, height = 0), size = 1.65, alpha = 0.8) + annotate("text", 
        x = 1, y = Inf, label = annotation, hjust = 0, vjust = 1.4, size = 3.4) + scale_color_manual(values = plot_palette, 
        guide = "none") + scale_fill_manual(values = plot_palette, guide = "none") + scale_y_continuous(expand = expansion(mult = c(0.06, 
        0.14))) + labs(title = panel_title, x = NULL, y = y_title) + theme_classic(base_family = "Helvetica", 
        base_size = 10) + theme(plot.title = element_text(face = "bold", size = 11, margin = margin(b = 5)), 
        axis.text.x = element_text(angle = 18, hjust = 1, color = "#222222"), axis.text.y = element_text(color = "#222222"), 
        axis.title.y = element_text(margin = margin(r = 8)), plot.margin = margin(5, 12, 8, 5))
}

figure1 <- make_panel("fkgl", "A. Flesch-Kincaid Grade Level", "Grade level")/make_panel("smog", "B. SMOG grade level", 
    "Grade level")/make_panel("gpt2_perplexity", "C. GPT-2 perplexity", "Perplexity") + plot_annotation(theme = theme(plot.background = element_rect(fill = "white", 
    color = NA)))

ggsave(file.path(output_dir, "figures", "figure1_paired_readability_perplexity.png"), figure1, width = 7.2, 
    height = 8.6, units = "in", dpi = 400, bg = "white")

ggsave(file.path(output_dir, "figures", "figure1_paired_readability_perplexity.pdf"), figure1, width = 7.2, 
    height = 8.6, units = "in", device = grDevices::pdf, bg = "white")

caption <- paste("Figure 1. Readability and GPT-2 perplexity across prompting conditions.", "Each line connects responses to the same vignette across the five conditions (n=20 vignettes).", 
    "Boxes show medians and interquartile ranges, whiskers extend to 1.5 times the interquartile range, and points show individual vignettes.", 
    "Omnibus p values were adjusted across the three outcomes using the Holm method.", "Lower FKGL and SMOG scores indicate easier reading. Lower GPT-2 perplexity indicates greater predictability under the GPT-2 reference model and does not measure clinical quality or accuracy.")

writeLines(caption, file.path(output_dir, "figures", "figure1_caption.txt"))

cat("Omnibus tests\n")

print(select(omnibus, outcome, test, statistic, df1, df2, p, p_holm_3_outcomes, effect_name, effect, 
    mauchly_p))

cat("\nPlanned advanced-versus-control comparisons\n")

print(table2, n = Inf)

cat("\nOutputs saved to", output_dir, "\n")
