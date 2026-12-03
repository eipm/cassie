# Figure S1. Equal average of the three clinicians' normalized weights.
export_figure_s1 <- function(weights_path, out) {
    suppressPackageStartupMessages(library(ggplot2))
    w <- read.csv(weights_path)
    stopifnot(nrow(w)==14,abs(sum(w$average_normalized_percent)-100)<1e-9)
    labels <- c('Multisystem breadth','Named pain mechanism','Narrowed & tracked thread','Evidence accuracy',
                'Evidence specificity','Guideline concordance','Citation accuracy & relevance','Calibrated uncertainty',
                'Information efficiency','Handed back','TTS-safe sourcing','No spoken headings or lists','Red-flag escalation','Stayed in scope')
    d <- data.frame(item=paste(seq_along(labels),labels,sep='. '),pct=w$average_normalized_percent,
                    group=factor(rep(c('Reasoning process','Evidence quality','Communication','Safety & scope'),c(3,5,4,2)),
                                 levels=c('Reasoning process','Evidence quality','Communication','Safety & scope')))
    d$item <- factor(d$item,levels=d$item[order(d$pct,decreasing=FALSE)])
    colors <- c('Reasoning process'='#4A71A8','Evidence quality'='#5C8E69','Communication'='#8A749A','Safety & scope'='#C0665B')
    p <- ggplot(d,aes(pct,item,fill=group))+
      geom_col(width=.62)+
      geom_vline(xintercept=100/14,linetype='dashed',color='#929398',linewidth=.55)+
      annotate('text',x=100/14,y=14.75,label='equal weighting (7.1%)',size=3.75,color='#6D6E74',family='Helvetica')+
      geom_text(aes(label=sprintf('%.1f%%',pct)),hjust=-.22,color='#33343A',size=4.1,family='Helvetica')+
      scale_fill_manual(values=colors,name=NULL)+
      scale_x_continuous(breaks=seq(0,12,2),limits=c(0,12.6),expand=expansion(mult=0))+
      scale_y_discrete(expand=expansion(add=c(.55,1.13)))+
      labs(title='Clinical importance weights, by rubric criterion',x='Normalized weight (% of total)',y=NULL)+
      theme_minimal(base_size=14,base_family='Helvetica')+
      theme(plot.title=element_text(size=17,face='plain',color='#282930',hjust=.5,margin=margin(b=10)),
            panel.grid.major.x=element_line(color='#E5E5E5',linewidth=.45),
            panel.grid.major.y=element_blank(),panel.grid.minor=element_blank(),
            axis.line.x=element_line(color='#B7B7B7',linewidth=.42),
            axis.text=element_text(color='#363740',size=13),
            axis.title.x=element_text(color='#363740',margin=margin(t=9)),
            axis.ticks.x=element_line(color='#B7B7B7',linewidth=.45),
            legend.position='bottom',legend.text=element_text(size=12,color='#363740'),
            legend.key.size=unit(.39,'cm'),legend.spacing.x=unit(.16,'cm'),
            plot.margin=margin(11,15,10,11),plot.background=element_rect(fill='white',color=NA))
    ggsave(file.path(out, 'CASSIE_Figure_S1_300dpi_combined_clinician_weights.png'),p,width=9.6,height=6.93,dpi=300,bg='white')
}
