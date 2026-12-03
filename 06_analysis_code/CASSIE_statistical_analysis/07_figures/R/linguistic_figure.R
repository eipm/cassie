# CASSIE Earlier five outcome language figure.
# Status: Earlier figure export.

suppressPackageStartupMessages({
    library(dplyr)
    library(tidyr)
    library(readr)
    library(ggplot2)
    library(patchwork)
})

input_file <- "data/cassie_integrated_nlp_metrics.csv"

omnibus_file <- "data/nlp_omnibus_tests.csv"

output_file <- "results/figure3_linguistic_metrics.png"

dir.create("results", showWarnings = FALSE)

arm_order <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", 
    "Advanced System Prompt + RAG")

metric_info <- tibble::tribble(~metric, ~short_label, ~units, "fkgl", "FKGL", "grade level", "smog", 
    "SMOG", "grade level", "gpt2_perplexity", "GPT-2 perplexity", "perplexity", "word_count", "Word count", 
    "words", "mtld", "MTLD", "MTLD units")

palette <- c(`No Scaffold` = "#4D4D4D", `Basic Prompt` = "#4E79A7", `Advanced System Prompt` = "#59A14F", 
    `Advanced System Prompt + MCP` = "#F28E2B", `Advanced System Prompt + RAG` = "#B07AA1")

short_arms <- c(`No Scaffold` = "No scaffold", `Basic Prompt` = "Basic", `Advanced System Prompt` = "Advanced", 
    `Advanced System Prompt + MCP` = "Advanced + MCP", `Advanced System Prompt + RAG` = "Advanced + RAG")

format_p <- function(p) {
    ifelse(is.na(p), "NA", ifelse(p < 0.001, "<0.001", sprintf("%.3f", p)))
}

d <- arrange(mutate(read_csv(input_file, show_col_types = FALSE), vignette = as.integer(vignette), condition = factor(condition, 
    levels = arm_order)), vignette, condition)

omnibus <- mutate(filter(read_csv(omnibus_file, show_col_types = FALSE), metric %in% metric_info$metric), 
    p_holm_five_outcomes = p.adjust(p, method = "holm"))

plot_data <- mutate(left_join(pivot_longer(select(d, vignette, condition, all_of(metric_info$metric)), 
    cols = all_of(metric_info$metric), names_to = "metric", values_to = "value"), metric_info, by = "metric"), 
    condition_short = factor(unname(short_arms[as.character(condition)]), levels = unname(short_arms)))

make_panel <- function(metric_name) {
    panel <- filter(plot_data, metric == metric_name)
    title <- metric_info$short_label[metric_info$metric == metric_name]
    units <- metric_info$units[metric_info$metric == metric_name]
    p_adj <- omnibus$p_holm_five_outcomes[omnibus$metric == metric_name]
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

panels <- lapply(metric_info$metric, make_panel)

figure <- panels[[1]] + panels[[2]] + panels[[3]] + panels[[4]] + panels[[5]] + plot_layout(design = "AABB\nCCDD\n#EE#") + 
    plot_annotation(theme = theme(plot.background = element_rect(fill = "white", color = NA)))

dir.create(dirname(output_file), recursive = TRUE, showWarnings = FALSE)

ggsave(output_file, figure, width = 7.3, height = 10, units = "in", dpi = 400, bg = "white")
