function generate_toolbox_preview(outputFile)
%GENERATE_TOOLBOX_PREVIEW Render seeded optimization results for the add-on.
arguments
    outputFile (1,1) string
end

seeds = 1:5;
budget = 100;
tpe = zeros(budget,numel(seeds));
random = tpe;
for k = 1:numel(seeds)
    tpe(:,k) = history(optuna.TPESampler(Seed=seeds(k)),budget);
    random(:,k) = history(optuna.RandomSampler(seeds(k)),budget);
end
study = optuna.create_study(directions=["minimize","minimize"], ...
    sampler=optuna.NSGAIISampler(Seed=7,PopulationSize=32));
study.optimize(@zdt1,320);
front = study.best_trials();
values = reshape([front.Values],2,[]).';
assert(size(values,1)>1);

fig = figure(Visible="off",Theme="light",Color="white",Position=[100 100 960 410]);
cleanup = onCleanup(@()close(fig));
layout = tiledlayout(fig,1,2,Padding="compact",TileSpacing="compact");
ax = nexttile(layout);
semilogy(ax,1:budget,median(tpe,2),LineWidth=2.5,Color="#136D82");
hold(ax,"on");
semilogy(ax,1:budget,median(random,2),"--",LineWidth=2,Color="#A44A12");
title(ax,"Rosenbrock minimization");
subtitle(ax,"Median best-so-far across 5 seeds");
xlabel(ax,"Trial"); ylabel(ax,"Objective");
legend(ax,["TPE","Random"],Location="northeast",FontName="Arial");
grid(ax,"on");

ax2 = nexttile(layout);
f1 = linspace(0,1,200);
plot(ax2,f1,1-sqrt(f1),"--",Color="#777777",LineWidth=1.5);
hold(ax2,"on");
scatter(ax2,values(:,1),values(:,2),32,"filled",MarkerFaceColor="#136D82");
title(ax2,"Two-variable ZDT1");
subtitle(ax2,"NSGA-II after 320 trials");
xlabel(ax2,"First objective"); ylabel(ax2,"Second objective");
legend(ax2,["Analytical front","Observed front"],Location="northeast",FontName="Arial");
grid(ax2,"on");
set([ax ax2],FontName="Arial",FontSize=14);
exportgraphics(layout,outputFile,Resolution=150,BackgroundColor="white");
end

function best = history(sampler,budget)
study = optuna.create_study(direction="minimize",sampler=sampler);
study.optimize(@rosenbrock,budget);
trials = study.trials_dataframe();
best = cummin(trials.value);
assert(numel(best)==budget && all(isfinite(best) & best>0));
end

function loss = rosenbrock(trial)
x = trial.suggest_float("x",-2,2);
y = trial.suggest_float("y",-1,3);
loss = (1-x)^2 + 100*(y-x^2)^2;
end

function values = zdt1(trial)
x = trial.suggest_float("x",0,1);
y = trial.suggest_float("y",0,1);
g = 1 + 9*y;
values = [x,g*(1-sqrt(x/g))];
end
