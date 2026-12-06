% run_gwo.m
% Grey Wolf Optimizer adapted to the Wu V4 core and fixed 78-second cycle.
% GWO's Alpha/Beta/Delta hierarchy and position-update equations are retained.
% Decision representation: three independent integer green times; phase 4
% is derived, and every GWO position is projected to a feasible 4-phase plan.
clear; clc;

currentFolder = fileparts(mfilename('fullpath'));
projectRoot = fileparts(fileparts(currentFolder));
addpath(genpath(projectRoot));
config = getSignalOptimizationConfig();

% The original GWO searches integer-valued green times. Keep this behavior.
% Fixed cycle: four green phases must total 60 s; each phase is 10..30 s.
numVars = 3;
lb = config.minGreenSeconds * ones(1,numVars);
ub = config.maxGreenSeconds * ones(1,numVars);
maxIter = 40;
popSize = 20;
paramTag = ['_Pop',num2str(popSize)];

disp('開始執行 GWO 最佳化（Wu V4，固定週期 78 秒），請稍候...');
totalTimer = tic;
[optimizerBestCost,bestX,gwo_history] = ...
    GWO_Core(popSize,maxIter,lb,ub,numVars,@evaluateSignalPlan,config);

bestPhases = decodeGWOPosition(bestX,config);
bestCost = evaluateSignalPlan(bestPhases);
initialPhases = config.initialPhases;
initialCost = evaluateSignalPlan(initialPhases);
totalElapsed = toc(totalTimer);

disp('============= GWO 最佳化完成 =============');
disp(['最佳號誌秒數 [EW直行 EW左轉 NS直行 NS左轉]: ',num2str(bestPhases)]);
disp(['該組合的總停等時間 (Cost): ',num2str(bestCost),' 秒']);
disp(['固定週期: ',num2str(config.cycleSeconds),' 秒']);
disp(['GWO 搜尋最佳目標值: ',num2str(optimizerBestCost),' 秒']);
disp(['總執行時間: ',num2str(totalElapsed,'%.2f'),' 秒']);
disp(newline);
disp(['初始號誌 [15 15 15 15] 總停等時間: ',num2str(initialCost),' 秒']);
if abs(initialCost)>eps
    improvement = ((initialCost-bestCost)/initialCost)*100;
else
    improvement = NaN;
end
disp(['總停等時間改善比例: ',num2str(improvement,'%.2f'),' %']);
disp('==========================================');

if ~isempty(gwo_history)
    historyTable = table(gwo_history(:,1),gwo_history(:,2), ...
        repmat(totalElapsed,size(gwo_history,1),1), ...
        'VariableNames',{'Iteration','BestCost','TotalElapsedSeconds'});
    baseName = ['GWO_',num2str(maxIter),paramTag,'_Convergence_Curve'];
    runNum = 1;
    reservePath = '';
    while true
        runTag = sprintf('_Run%03d',runNum);
        savePath = fullfile(currentFolder,[baseName,runTag,'.xlsx']);
        reservePath = fullfile(currentFolder,[baseName,runTag,'.reserve']);
        if ~exist(savePath,'file')
            reserveFile = javaObject('java.io.File',reservePath);
            if reserveFile.createNewFile(), break; end
        end
        runNum = runNum+1;
    end
    fprintf('本次模擬編號：第 %d 次\n',runNum);
    try
        writetable(historyTable,savePath);
        disp(['收斂曲線已匯出至：',savePath]);
        if exist(reservePath,'file'), delete(reservePath); end
    catch ME
        if exist(reservePath,'file'), delete(reservePath); end
        rethrow(ME);
    end
end

% -------------------------------------------------------------------------
% GWO core. The canonical GWO A/C coefficient and Alpha/Beta/Delta update
% equations below are unchanged. Only feasible-plan encoding/repair is added.
% -------------------------------------------------------------------------
function [Alpha_score,Alpha_pos,Convergence_curve] = ...
    GWO_Core(SearchAgents_no,Max_iter,lb,ub,dim,fobj,config)

gwoStream = RandStream('mt19937ar','Seed',303);
feasiblePlans = enumerateFeasiblePlans(config);

Alpha_pos = zeros(1,dim); Alpha_score = inf;
Beta_pos = zeros(1,dim); Beta_score = inf;
Delta_pos = zeros(1,dim); Delta_score = inf;

% Initialize every wolf with a feasible plan, rather than wasting initial
% agents on points that violate the fixed-cycle equality.
Positions = zeros(SearchAgents_no,dim);
for i = 1:SearchAgents_no
    selected = randi(gwoStream,size(feasiblePlans,1));
    Positions(i,:) = feasiblePlans(selected,1:dim);
end

Convergence_curve = zeros(Max_iter,2);
for iter = 1:Max_iter
    fitness = zeros(SearchAgents_no,1);
    for i = 1:SearchAgents_no
        Positions(i,:) = projectToFeasible(Positions(i,:),feasiblePlans,config);
        fourPhasePlan = decodeGWOPosition(Positions(i,:),config);
        fitness(i) = fobj(fourPhasePlan);
    end

    [sortedFitness,order] = sort(fitness,'ascend');
    Alpha_score = sortedFitness(1);
    Alpha_pos = Positions(order(1),:);
    if SearchAgents_no>=2
        Beta_score = sortedFitness(2); Beta_pos = Positions(order(2),:);
    else
        Beta_score = Alpha_score; Beta_pos = Alpha_pos;
    end
    if SearchAgents_no>=3
        Delta_score = sortedFitness(3); Delta_pos = Positions(order(3),:);
    else
        Delta_score = Beta_score; Delta_pos = Beta_pos;
    end

    % Standard GWO control parameter decreases linearly from 2 to 0.
    a = 2 - iter*(2/Max_iter);
    for i = 1:SearchAgents_no
        for j = 1:dim
            r1 = rand(gwoStream); r2 = rand(gwoStream);
            A1 = 2*a*r1-a; C1 = 2*r2;
            D_alpha = abs(C1*Alpha_pos(j)-Positions(i,j));
            X1 = Alpha_pos(j)-A1*D_alpha;

            r1 = rand(gwoStream); r2 = rand(gwoStream);
            A2 = 2*a*r1-a; C2 = 2*r2;
            D_beta = abs(C2*Beta_pos(j)-Positions(i,j));
            X2 = Beta_pos(j)-A2*D_beta;

            r1 = rand(gwoStream); r2 = rand(gwoStream);
            A3 = 2*a*r1-a; C3 = 2*r2;
            D_delta = abs(C3*Delta_pos(j)-Positions(i,j));
            X3 = Delta_pos(j)-A3*D_delta;

            % Keep the original GWO position update and integer-valued GWO.
            Positions(i,j) = round((X1+X2+X3)/3);
        end
        % Constraint repair occurs after the canonical update, so all wolves
        % entering the next evaluation are legal 78-second signal plans.
        Positions(i,:) = projectToFeasible(Positions(i,:),feasiblePlans,config);
    end

    Convergence_curve(iter,:) = [iter,Alpha_score];
    fprintf('代數 (Iteration): %2d | 目前最佳總停等時間: %7.2f 秒\n', ...
        iter,Alpha_score);
end
end

function plans = enumerateFeasiblePlans(config)
% Enumerate integer plans: each phase in [10,30], total green = 60.
v = config.minGreenSeconds:config.maxGreenSeconds;
[A,B,C] = ndgrid(v,v,v);
g1 = A(:); g2 = B(:); g3 = C(:);
g4 = config.totalGreenSeconds-g1-g2-g3;
valid = g4>=config.minGreenSeconds & g4<=config.maxGreenSeconds;
plans = [g1(valid),g2(valid),g3(valid),g4(valid)];
assert(~isempty(plans),'run_gwo:NoFeasiblePlans', ...
    'No integer-valued plans satisfy the configured fixed cycle.');
end

function plan = decodeGWOPosition(x,config)
x = round(reshape(x,1,[]));
plan = [x,config.totalGreenSeconds-sum(x)];
end

function x = projectToFeasible(rawX,feasiblePlans,config)
% Deterministic nearest-feasible repair in the actual four-phase space.
rawX = round(reshape(rawX,1,[]));
rawPlan = [rawX,config.totalGreenSeconds-sum(rawX)];
dist2 = sum((feasiblePlans-rawPlan).^2,2);
[~,idx] = min(dist2);
x = feasiblePlans(idx,1:3);
% Defensive invariant: the decoder must reproduce a legal plan.
checkPlan = decodeGWOPosition(x,config);
assert(sum(checkPlan)==config.totalGreenSeconds && ...
    all(checkPlan>=config.minGreenSeconds) && ...
    all(checkPlan<=config.maxGreenSeconds), ...
    'run_gwo:ProjectionFailure','GWO feasibility projection failed.');
end
